# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashRefresh < Pgtk::Test
  READ = 'SELECT n FROM report'

  def test_refreshes_the_qualified_view
    fake_pool do |pool|
      prepare(pool)
      stash = Pgtk::Stash.new(pool)
      assert_equal('1', stash.exec(READ).first.fetch('n'))
      other = 'SELECT title FROM book ORDER BY id'
      assert_equal(['first'], stash.exec(other).map { |row| row.fetch('title') })
      pool.exec("INSERT INTO book (title) VALUES ('second')")
      assert_equal('1', stash.exec(READ).first.fetch('n'))
      assert_empty(stash.exec(['refresh /* view */ materialized view', '"ledger" . "report" with data']))
      assert_equal('2', stash.exec(READ).first.fetch('n'))
      pool.stub(:exec, ->(*) { flunk('refresh evicted an unrelated cached read') }) do
        assert_equal(['first'], stash.exec(other).map { |row| row.fetch('title') })
      end
    end
  end

  def test_refreshes_concurrently
    fake_pool do |pool|
      prepare(pool)
      stash = Pgtk::Stash.new(pool)
      assert_equal('1', stash.exec(READ).first.fetch('n'))
      pool.exec("INSERT INTO book (title) VALUES ('second')")
      assert_raises(PG::ObjectNotInPrerequisiteState) do
        stash.exec('REFRESH MATERIALIZED VIEW CONCURRENTLY ledger.report')
      end
      pool.stub(:exec, ->(*) { flunk('a rejected refresh evicted the stored result') }) do
        assert_equal('1', stash.exec(READ).first.fetch('n'))
      end
      pool.exec('CREATE UNIQUE INDEX report_marker ON ledger.report(marker)')
      assert_empty(stash.exec("REFRESH MATERIALIZED VIEW -- keep the line ending\n CONCURRENTLY ledger.report"))
      assert_equal('2', stash.exec(READ).first.fetch('n'))
    end
  end

  def test_refreshes_unicode_identifiers
    fake_pool do |pool|
      prepare(pool)
      stash = Pgtk::Stash.new(pool)
      assert_equal('1', stash.exec(READ).first.fetch('n'))
      pool.exec("INSERT INTO book (title) VALUES ('second')")
      stash.exec('REFRESH MATERIALIZED VIEW U&"ledg\0065r".U&"repo!0072!0074" /*escape*/ UESCAPE \'!\'')
      assert_equal('2', stash.exec(READ).first.fetch('n'))
      pool.exec("INSERT INTO book (title) VALUES ('third')")
      stash.exec('REFRESH MATERIALIZED VIEW U&"repo\+000072t"')
      assert_equal('3', stash.exec(READ).first.fetch('n'))
    end
  end

  def test_respects_unpopulated_views
    fake_pool do |pool|
      prepare(pool)
      stash = Pgtk::Stash.new(pool)
      assert_equal('1', stash.exec(READ).first.fetch('n'))
      stash.exec('REFRESH MATERIALIZED VIEW ledger.report WITH NO DATA')
      assert_raises(PG::ObjectNotInPrerequisiteState) { stash.exec(READ) }
      stash.exec('REFRESH MATERIALIZED VIEW ledger.report')
      assert_equal('1', stash.exec(READ).first.fetch('n'))
    end
  end

  def test_preserves_ordinary_read_caching
    fake_pool do |pool|
      prepare(pool)
      stash = Pgtk::Stash.new(pool)
      sql = [
        'SELECT $x$; REFRESH MATERIALIZED VIEW ledger.report$x$ AS hint',
        'FROM book /* ; REFRESH MATERIALIZED VIEW other */'
      ].join(' ')
      first = stash.exec(sql)
      pool.stub(:exec, ->(*) { flunk('a quoted or commented command was treated as a refresh') }) do
        assert_equal(first, stash.exec(sql))
      end
    end
  end

  def test_delivers_the_live_result_after_refresh
    fake_pool do |pool|
      prepare(pool)
      stash = Pgtk::Stash.new(pool)
      assert_equal('1', stash.exec(READ).first.fetch('n'))
      pool.exec("INSERT INTO book (title) VALUES ('second')")
      failure = RuntimeError.new('callback stopped')
      actual =
        assert_raises(RuntimeError) do
          stash.exec('REFRESH MATERIALIZED VIEW ledger.report') do |res|
            assert_equal('REFRESH MATERIALIZED VIEW', res.cmd_status)
            raise(failure)
          end
        end
      assert_same(failure, actual)
      assert_equal('callback stopped', actual.message)
      assert_equal('2', stash.exec(READ).first.fetch('n'))
    end
  end

  def test_preserves_committed_refreshes
    fake_pool do |pool|
      prepare(pool)
      stash = Pgtk::Stash.new(pool)
      assert_equal('1', stash.exec(READ).first.fetch('n'))
      pool.exec("INSERT INTO book (title) VALUES ('second')")
      refresh = 'REFRESH MATERIALIZED VIEW ledger.report'
      assert_raises(PG::DivisionByZero) { stash.exec("BEGIN; #{refresh}; COMMIT; SELECT 1 / 0") }
      assert_equal('2', stash.exec(READ).first.fetch('n'))
      pool.exec("INSERT INTO book (title) VALUES ('third')")
      execute = pool.method(:exec)
      lost =
        lambda do |*args|
          execute.call(*args)
          raise(PG::ConnectionBad, 'refresh acknowledgement lost')
        end
      pool.stub(:exec, lost) { assert_raises(PG::ConnectionBad) { stash.exec(refresh) } }
      assert_equal('3', stash.exec(READ).first.fetch('n'))
    end
  end

  def test_exposes_the_refresh_to_its_own_transaction
    fake_pool do |pool|
      prepare(pool)
      stash = Pgtk::Stash.new(pool)
      assert_equal('1', stash.exec(READ).first.fetch('n'))
      pool.exec("INSERT INTO book (title) VALUES ('second')")
      refresh = 'REFRESH MATERIALIZED VIEW ledger.report'
      assert_raises(RuntimeError) do
        stash.transaction do |txn|
          txn.exec(refresh)
          assert_equal('2', txn.exec(READ).first.fetch('n'))
          assert_equal('2', txn.exec('SELECT n FROM report WHERE n > 0').first.fetch('n'))
          raise(RuntimeError, 'roll back')
        end
      end
      assert_equal('1', stash.exec('SELECT n FROM report WHERE n > 0').first.fetch('n'))
      pool.stub(:exec, ->(*) { flunk('rollback discarded the previously cached rows') }) do
        assert_equal('1', stash.exec(READ).first.fetch('n'))
      end
      stash.transaction { |txn| txn.exec(refresh) }
      assert_equal('2', stash.exec(READ).first.fetch('n'))
      pool.exec("INSERT INTO book (title) VALUES ('third')")
      assert_raises(RuntimeError) do
        stash.transaction do |txn|
          txn.exec(refresh)
          txn.exec('COMMIT')
          raise(RuntimeError, 'already committed')
        end
      end
      assert_equal('3', stash.exec(READ).first.fetch('n'))
    end
  end

  private

  def prepare(pool)
    pool.exec('CREATE SCHEMA ledger')
    pool.exec("INSERT INTO book (title) VALUES ('first')")
    pool.exec('CREATE MATERIALIZED VIEW ledger.report AS SELECT 1 AS marker, count(*) AS n FROM book')
    pool.exec('ALTER ROLE CURRENT_USER SET search_path TO ledger, public')
    pool.exec('SET search_path TO ledger, public')
  end
end
