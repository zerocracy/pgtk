# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashTableFunctions < Pgtk::Test
  def test_reads_from_a_function_without_a_table
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      assert_equal(
        [{ 'n' => '2' }, { 'n' => '3' }],
        stash.exec('SELECT n FROM generate_series(2, $1::integer) AS series(n)', [3])
      )
      assert_equal(
        [{ 'word' => 'a' }, { 'word' => 'b' }],
        stash.exec(['SELECT word FROM', 'pg_catalog."unnest"($1::text[]) AS words(word)'], ['{a,b}'])
      )
      assert_equal([{ 'n' => '4' }], stash.exec('SELECT n FROM ROWS FROM (generate_series(4, 4)) AS series(n)'))
      assert_equal(2, stash.exec('SELECT * FROM generate_series(1, 2)', &:ntuples))
      assert_raises(ArgumentError) { stash.exec('SELECT 1') }
    end
  end

  def test_rechecks_a_lateral_function_after_a_write
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('A')")
      pool.exec('CREATE TABLE review (book_id integer)')
      pool.exec(<<~SQL)
        CREATE FUNCTION review_count(integer) RETURNS TABLE(total bigint) LANGUAGE SQL STABLE AS $body$
          SELECT count(*) FROM review WHERE book_id = $1
        $body$
      SQL
      stash = Pgtk::Stash.new(pool)
      queries = [
        'SELECT total FROM book CROSS JOIN LATERAL public.review_count(book.id)',
        'SELECT total FROM book AS source, public.review_count(source.id)'
      ]
      queries.each { |query| assert_equal([{ 'total' => '0' }], stash.exec(query)) }
      stash.exec('INSERT INTO review (book_id) VALUES (1)')
      queries.each { |query| assert_equal([{ 'total' => '1' }], stash.exec(query)) }
    end
  end

  def test_preserves_cache_hits_for_quoted_text
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      query = "SELECT 'FROM unnest(' AS note, $$JOIN f()$$ AS text FROM book /* FROM fn() */"
      assert_same(stash.exec(query), stash.exec(query))
    end
  end

  def test_keeps_write_invalidation_with_a_function
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT title FROM book'
      assert_empty(stash.exec(query))
      stash.exec('INSERT INTO book (title) SELECT n::text FROM generate_series(1, 1) AS numbers(n)')
      assert_equal([{ 'title' => '1' }], stash.exec(query))
    end
  end
end
