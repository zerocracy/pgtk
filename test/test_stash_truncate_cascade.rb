# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'timeout'
require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashTruncateCascade < Pgtk::Test
  CHILD = 'SELECT count(*) AS n FROM chapter'
  GRAND = 'SELECT count(*) AS n FROM note'
  CASCADE = 'TRUNCATE TABLE book CASCADE'

  def test_expires_transitive_foreign_keys
    fake_pool(2) do |pool|
      stash = Pgtk::Stash.new(pool, refill: nil, retirement: nil, capping: nil)
      stash.start!
      seed(pool)
      assert_equal(%w[1 1], [CHILD, GRAND].map { |sql| stash.exec(sql).first.fetch('n') })
      calls = 0
      stash.exec(['SELECT 1;', 'truncate /* list */ table ONLY public.book restart identity cAsCaDe']) do |rows|
        calls += 1
        assert_equal('TRUNCATE TABLE', rows.cmd_status)
        assert_equal('0', stash.exec(GRAND).first.fetch('n'))
      end
      assert_equal(1, calls)
      assert_equal(%w[0 0], [CHILD, GRAND].map { |sql| stash.exec(sql).first.fetch('n') })
      pool.stub(:exec, ->(*) { flunk('the refreshed descendant should be cached') }) do
        assert_equal('0', stash.exec(GRAND).first.fetch('n'))
      end
    end
  end

  def test_isolates_truncation_until_commit
    fake_pool(2) do |pool|
      seed(pool)
      stash = Pgtk::Stash.new(pool)
      assert_equal('1', stash.exec(CHILD).first.fetch('n'))
      error = RuntimeError.new('roll back')
      assert_raises(RuntimeError) do
        stash.transaction do |tx|
          tx.exec(CASCADE)
          assert_equal('0', tx.exec(CHILD).first.fetch('n'))
          pool.stub(:exec, ->(*) { flunk('the shared cache expired before COMMIT') }) do
            assert_equal('1', stash.exec(CHILD).first.fetch('n'))
          end
          raise(error)
        end
      end.then { |caught| assert_same(error, caught) }
      assert_equal('1', stash.exec(CHILD).first.fetch('n'))
      assert_equal('1', pool.exec(CHILD).first.fetch('n'))
      stash.transaction do |tx|
        tx.exec(CASCADE)
        'saved'
      end.then { |result| assert_equal('saved', result) }
      assert_equal('0', stash.exec(CHILD).first.fetch('n'))
    end
  end

  def test_rejects_late_reads
    fake_pool(2) do |pool|
      seed(pool)
      stash = Pgtk::Stash.new(pool)
      pending = nil
      paused(pool, CHILD) do |ready, release|
        pending = Thread.new { stash.exec(CHILD) }
        Timeout.timeout(5) { ready.pop }
        stash.exec(CASCADE)
      ensure
        release << true
      end
      assert_equal('1', pending.value.first.fetch('n'))
      assert_equal('0', stash.exec(CHILD).first.fetch('n'))
    end
  end

  def test_rejects_late_refills
    fake_pool(2) do |pool|
      seed(pool)
      stash = Pgtk::Stash.new(pool, refill: nil, retirement: nil, capping: nil, delay: 0)
      stash.start!
      assert_equal('1', stash.exec(CHILD).first.fetch('n'))
      workers = stash.instance_variable_get(:@tpool)
      Time.stub(:now, Time.now) do
        stash.exec('UPDATE chapter SET id = id')
        paused(pool, CHILD) do |ready, release|
          stash.__send__(:replenish, CHILD)
          Timeout.timeout(5) { ready.pop }
          stash.exec(CASCADE)
        ensure
          release << true
          workers.shutdown
          workers.wait_for_termination(5)
        end
      end
      assert_equal('0', stash.exec(CHILD).first.fetch('n'))
    end
  end

  def test_keeps_unrelated_reads_after_other_commands
    fake_pool do |pool|
      seed(pool)
      pool.exec('CREATE TABLE cascade (n int)')
      stash = Pgtk::Stash.new(pool)
      assert_equal('1', stash.exec(GRAND).first.fetch('n'))
      pool.exec('DELETE FROM note')
      assert_raises(PG::FeatureNotSupported) { stash.exec('TRUNCATE book RESTRICT') }
      assert_raises(PG::UndefinedTable) { stash.exec('TRUNCATE missing_table CASCADE') }
      stash.exec('TRUNCATE ONLY cascade')
      stash.exec('TRUNCATE TABLE "cascade" /* CASCADE */')
      stash.exec("SELECT 'TRUNCATE book CASCADE' AS hint FROM book")
      assert_equal('1', stash.exec(GRAND).first.fetch('n'))
      stash.exec('TRUNCATE TABLE"book"CASCADE')
      assert_equal('0', stash.exec(GRAND).first.fetch('n'))
    end
  end

  def test_expires_partially_committed_batches
    fake_pool do |pool|
      seed(pool)
      stash = Pgtk::Stash.new(pool)
      assert_equal('1', stash.exec(GRAND).first.fetch('n'))
      assert_raises(PG::DivisionByZero) { stash.exec("BEGIN; #{CASCADE}; COMMIT; SELECT 1 / 0") }
      assert_equal('0', pool.exec(GRAND).first.fetch('n'))
      assert_equal('0', stash.exec(GRAND).first.fetch('n'))
    end
  end

  def test_expires_when_the_reply_is_lost
    fake_pool do |pool|
      seed(pool)
      stash = Pgtk::Stash.new(pool)
      assert_equal('1', stash.exec(CHILD).first.fetch('n'))
      execute = pool.method(:exec)
      lost = IOError.new('reply lost')
      after =
        lambda do |*args|
          execute.call(*args)
          raise(lost)
        end
      pool.stub(:exec, after) do
        assert_raises(IOError) { stash.exec(CASCADE) }.then { |error| assert_same(lost, error) }
      end
      assert_equal('0', stash.exec(CHILD).first.fetch('n'))
    end
  end

  def test_refreshes_after_an_ambiguous_commit
    fake_pool do |pool|
      seed(pool)
      stash = Pgtk::Stash.new(pool)
      assert_equal('1', stash.exec(CHILD).first.fetch('n'))
      commit = pool.method(:transaction)
      lost = PG::ConnectionBad.new('commit reply lost')
      after =
        lambda do |&block|
          commit.call(&block)
          raise(lost)
        end
      pool.stub(:transaction, after) do
        assert_raises(PG::ConnectionBad) { stash.transaction { |tx| tx.exec(CASCADE) } }
          .then { |error| assert_same(lost, error) }
      end
      assert_equal('0', pool.exec(CHILD).first.fetch('n'))
      assert_equal('0', stash.exec(CHILD).first.fetch('n'))
    end
  end

  def test_preserves_reads_after_a_rejected_commit
    fake_pool do |pool|
      seed(pool)
      pool.exec('CREATE TABLE other (book_id int REFERENCES book(id) DEFERRABLE INITIALLY DEFERRED)')
      stash = Pgtk::Stash.new(pool)
      assert_equal('1', stash.exec(CHILD).first.fetch('n'))
      assert_raises(PG::ForeignKeyViolation) do
        stash.transaction do |tx|
          tx.exec(CASCADE)
          tx.exec('INSERT INTO other VALUES (999)')
        end
      end
      assert_equal('1', pool.exec(CHILD).first.fetch('n'))
      pool.stub(:exec, ->(*) { flunk('the server rolled the truncation back') }) do
        assert_equal('1', stash.exec(CHILD).first.fetch('n'))
      end
    end
  end

  private

  def seed(pool)
    pool.exec('CREATE TABLE chapter (id int PRIMARY KEY, book_id int REFERENCES book(id))')
    pool.exec('CREATE TABLE note (chapter_id int)')
    pool.exec('ALTER TABLE note ADD FOREIGN KEY (chapter_id) REFERENCES chapter(id) ON DELETE NO ACTION')
    pool.exec("INSERT INTO book (title) VALUES ('old')")
    pool.exec('INSERT INTO chapter SELECT 7, id FROM book')
    pool.exec('INSERT INTO note VALUES (7)')
  end

  def paused(pool, query)
    ready = Queue.new
    release = Queue.new
    execute = pool.method(:exec)
    pause =
      lambda do |sql, *args, &block|
        execute.call(sql, *args, &block).tap do
          if sql == query
            ready << true
            release.pop
          end
        end
      end
    pool.stub(:exec, pause) { yield(ready, release) }
  end
end
