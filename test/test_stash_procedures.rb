# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'delegate'
require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashProcedures < Pgtk::Test
  BOOKS = 'SELECT title FROM book ORDER BY id'
  PROCEDURE = <<~SQL
    CREATE PROCEDURE add_book(text) LANGUAGE SQL AS $body$
      INSERT INTO book (title) VALUES ($1)
    $body$
  SQL

  def test_executes_every_call_and_expires_its_writes
    fake_pool do |pool|
      pool.exec(PROCEDURE)
      stash = Pgtk::Stash.new(pool)
      assert_empty(stash.exec(BOOKS))
      2.times { stash.exec(['/* execute */ CaLl', 'public.add_book($1)'], ['A  B']) }
      assert_equal([{ 'title' => 'A  B' }] * 2, stash.exec(BOOKS))
      stash.exec("SELECT 1; -- another statement\n CALL add_book('C')")
      assert_equal('C', stash.exec(BOOKS).last.fetch('title'))
      assert_equal(3, stash.exec(BOOKS).size)
    end
  end

  def test_expires_anonymous_writes
    fake_pool do |pool|
      pool.exec(PROCEDURE)
      stash = Pgtk::Stash.new(pool)
      assert_empty(stash.exec(BOOKS))
      stash.exec("DO $body$ BEGIN CALL add_book('two  spaces'); END $body$")
      assert_equal([{ 'title' => 'two  spaces' }], stash.exec(BOOKS))
      query = "SELECT '; CALL add_book()' AS note, $$; DO$$ FROM book /* ; CALL ignored() */"
      assert_same(stash.exec(query), stash.exec(query))
      assert_same(stash.exec(BOOKS), stash.exec(BOOKS))
    end
  end

  def test_respects_the_transaction_boundary
    fake_pool(2) do |pool|
      pool.exec(PROCEDURE)
      stash = Pgtk::Stash.new(pool)
      assert_empty(stash.exec(BOOKS))
      stash.transaction do |session|
        session.exec("CALL add_book('committed')")
        assert_equal([{ 'title' => 'committed' }], session.exec(BOOKS))
        assert_empty(stash.exec(BOOKS))
      end
      assert_equal([{ 'title' => 'committed' }], stash.exec(BOOKS))
      catch(:cancel) do
        stash.transaction do |session|
          session.exec("CALL add_book('temporary')")
          assert_equal(2, session.exec(BOOKS).size)
          throw(:cancel)
        end
      end
      assert_equal([{ 'title' => 'committed' }], stash.exec(BOOKS))
      assert_same(stash.exec(BOOKS), stash.exec(BOOKS))
    end
  end

  def test_rejects_a_call_after_a_transaction
    fake_pool do |pool|
      pool.exec(PROCEDURE)
      stash = Pgtk::Stash.new(pool)
      previous = stash.transaction { |session| session }
      assert_raises(IOError) { previous.exec("CALL add_book('late')") }
      assert_empty(stash.exec(BOOKS))
      assert_same(stash.exec(BOOKS), stash.exec(BOOKS))
    end
  end

  def test_discards_a_read_fetched_before_the_call
    fake_pool do |pool|
      pool.exec(PROCEDURE)
      proxy = SimpleDelegator.new(pool)
      stash = Pgtk::Stash.new(proxy)
      pending = true
      proxy.define_singleton_method(:exec) do |query, *args|
        pool.exec(query, *args).tap do
          if pending && query == BOOKS
            pending = false
            stash.exec("CALL add_book('later')")
          end
        end
      end
      assert_empty(stash.exec(BOOKS))
      assert_equal([{ 'title' => 'later' }], stash.exec(BOOKS))
    end
  end

  def test_expires_partial_commits_on_failure
    fake_pool do |pool|
      pool.exec(<<~SQL)
        CREATE PROCEDURE partial() LANGUAGE plpgsql AS $body$
          BEGIN
            INSERT INTO book (title) VALUES ('earlier');
            COMMIT;
            RAISE EXCEPTION 'second step failed';
          END
        $body$
      SQL
      stash = Pgtk::Stash.new(pool)
      assert_empty(stash.exec(BOOKS))
      assert_raises(PG::RaiseException) { stash.exec('CALL partial()') }
      assert_equal([{ 'title' => 'earlier' }], stash.exec(BOOKS))
      assert_same(stash.exec(BOOKS), stash.exec(BOOKS))
    end
  end
end
