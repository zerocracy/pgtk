# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'delegate'
require 'json'
require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashPlans < Pgtk::Test
  def test_plans_a_query_without_a_table
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      rows = stash.exec(['/* plan */ eXpLaIn (FORMAT JSON)', 'SELECT $1::integer'], [12])
      assert_equal(1, rows.size)
      assert_equal('Result', JSON.parse(rows.first.fetch('QUERY PLAN')).first.dig('Plan', 'Node Type'))
      assert_raises(ArgumentError) { stash.exec('SELECT 1') }
    end
  end

  def test_analyzes_every_execution
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('A')")
      pool.exec('CREATE TABLE visits (title text)')
      pool.exec(<<~SQL)
        CREATE FUNCTION visit(text) RETURNS text LANGUAGE plpgsql AS $body$
          BEGIN
            INSERT INTO visits VALUES ($1);
            RETURN $1;
          END
        $body$
      SQL
      stash = Pgtk::Stash.new(pool)
      visits = 'SELECT title FROM visits'
      assert_empty(stash.exec(visits))
      2.times { stash.exec('EXPLAIN (ANALYZE, COSTS OFF) SELECT visit(title) FROM book') }
      assert_equal([{ 'title' => 'A' }] * 2, pool.exec(visits))
      assert_equal(pool.exec(visits), stash.exec(visits))
      assert_same(stash.exec(visits), stash.exec(visits))
    end
  end

  def test_refreshes_a_plan_after_a_schema_change
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      query = 'EXPLAIN (VERBOSE, COSTS OFF) SELECT * FROM book'
      refute_includes(stash.exec(query).to_s, 'shelf')
      pool.exec('ALTER TABLE book ADD COLUMN shelf integer')
      assert_includes(stash.exec(query).to_s, 'shelf')
      ordinary = "SELECT 'EXPLAIN ANALYZE' AS note FROM book"
      assert_same(stash.exec(ordinary), stash.exec(ordinary))
    end
  end

  def test_expires_rows_changed_by_analyzed_updates
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('original')")
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT title FROM book'
      assert_equal([{ 'title' => 'original' }], stash.exec(query))
      stash.exec("-- trace\n /* one /* two */ */ explain analyze update public.book set title = 'two  words'")
      assert_equal([{ 'title' => 'two  words' }], stash.exec(query))
    end
  end

  def test_expires_quoted_and_commented_updates
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('A')")
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT title FROM book'
      assert_equal([{ 'title' => 'A' }], stash.exec(query))
      stash.exec(%q(EXPLAIN ANALYZE UPDATE "book" SET title = 'B'))
      assert_equal([{ 'title' => 'B' }], stash.exec(query))
      stash.exec("EXPLAIN (ANALYSE) UPDATE /* checked */ public.book SET title = 'C'")
      assert_equal([{ 'title' => 'C' }], stash.exec(query))
    end
  end

  def test_expires_reads_when_a_transaction_finishes
    fake_pool(2) do |pool|
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT title FROM book ORDER BY id'
      assert_empty(stash.exec(query))
      previous = nil
      stash.transaction do |session|
        previous = session
        2.times { session.exec("EXPLAIN ANALYZE INSERT INTO book (title) VALUES ('A')") }
        assert_equal(2, session.exec(query).size)
        assert_empty(stash.exec(query))
      end
      assert_equal(2, stash.exec(query).size)
      assert_raises(IOError) { previous.exec('EXPLAIN ANALYZE DELETE FROM book') }
      catch(:cancel) do
        stash.transaction do |session|
          session.exec('EXPLAIN ANALYZE DELETE FROM book')
          assert_empty(session.exec(query))
          throw(:cancel)
        end
      end
      assert_equal(2, stash.exec(query).size)
      assert_same(stash.exec(query), stash.exec(query))
    end
  end

  def test_releases_a_copied_session
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT title FROM book'
      copy =
        stash.transaction do |session|
          duplicate = session.dup
          duplicate.exec("EXPLAIN ANALYZE INSERT INTO book (title) VALUES ('copy')")
          duplicate
        end
      assert_equal([{ 'title' => 'copy' }], stash.exec(query))
      assert_same(stash.exec(query), stash.exec(query))
      assert_raises(IOError) { copy.exec('EXPLAIN ANALYZE DELETE FROM book') }
      assert_same(stash.exec(query), stash.exec(query))
    end
  end

  def test_shares_a_reservation_with_frozen_sessions
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT title FROM book'
      catch(:cancel) do
        stash.transaction do |session|
          session.freeze
          session.exec("EXPLAIN ANALYZE INSERT INTO book (title) VALUES ('temporary')")
          session.clone.exec('EXPLAIN ANALYZE SELECT count(*) FROM book')
          assert_equal([{ 'title' => 'temporary' }], session.exec(query))
          throw(:cancel)
        end
      end
      assert_empty(stash.exec(query))
      assert_same(stash.exec(query), stash.exec(query))
    end
  end

  def test_discards_a_read_fetched_before_analysis
    fake_pool do |pool|
      proxy = SimpleDelegator.new(pool)
      stash = Pgtk::Stash.new(proxy)
      query = 'SELECT title FROM book'
      pending = true
      proxy.define_singleton_method(:exec) do |sql, *args|
        pool.exec(sql, *args).tap do
          if pending && sql == query
            pending = false
            stash.exec("EXPLAIN ANALYZE INSERT INTO book (title) VALUES ('A')")
          end
        end
      end
      assert_empty(stash.exec(query))
      assert_equal([{ 'title' => 'A' }], stash.exec(query))
    end
  end
end
