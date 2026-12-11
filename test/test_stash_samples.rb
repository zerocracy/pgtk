# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashSamples < Pgtk::Test
  def test_draws_each_table_sample
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('first'), ('second')")
      pool.exec("SET sample.percent = '0'")
      stash = Pgtk::Stash.new(pool)
      sql = "SELECT id FROM book TABLESAMPLE BERNOULLI(current_setting('sample.percent')::real) ORDER BY id"
      assert_empty(stash.exec(sql))
      pool.exec("SET sample.percent = '100'")
      assert_equal(pool.exec(sql), stash.exec(sql))
      assert_equal(2, stash.exec(sql, &:ntuples))
      commented = ['SELECT id FROM book TABLESAMPLE -- method on the next line', "\n pg_catalog.bernoulli(100)"]
      assert_equal(2, stash.exec(commented).length)
      assert_equal(pool.exec(commented), stash.exec(commented))
    end
  end

  def test_forwards_nested_and_repeatable_samples
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('first'), ('second')")
      stash = Pgtk::Stash.new(pool)
      query = 'WITH sampled AS (SELECT id FROM book tablesample "system"($1) REPEATABLE(1)) SELECT id FROM sampled'
      dispatched = 0
      actual = pool.method(:exec)
      counting =
        lambda do |*args, &block|
          dispatched += 1
          actual.call(*args, &block)
        end
      pool.stub(:exec, counting) do
        assert_equal(2, stash.exec(query, [100]).length)
        assert_equal(2, stash.exec(query, [100]).length)
        locked = '(select id from book tablesample bernoulli(100) for no key update)'
        assert_equal(2, stash.exec(locked, &:ntuples))
        assert_equal(2, stash.exec(locked, &:ntuples))
        label = 'SELECT id AS merge FROM book tablesample bernoulli(100)'
        assert_equal(2, stash.exec(label, &:ntuples))
        assert_equal(2, stash.exec(label, &:ntuples))
        assert_equal(6, dispatched)
      end
    end
  end

  def test_preserves_cached_rows_and_sampled_writes
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('first')")
      stash = Pgtk::Stash.new(pool)
      text = 'SELECT $q$TABLESAMPLE bernoulli(100)$q$ AS hint FROM book /* TABLESAMPLE system(5) */'
      old = stash.exec(text)
      pool.stub(:exec, ->(*) { flunk('sample text changed ordinary cache behavior') }) do
        assert_equal(old, stash.exec(text))
      end
      stash.exec('INSERT INTO book (title) SELECT title FROM book TABLESAMPLE BERNOULLI(100)')
      assert_equal(2, stash.exec(text).length)
      titles = 'SELECT title FROM book ORDER BY id'
      assert_equal(%w[first first], stash.exec(titles).map { |row| row.fetch('title') })
      stash.exec(
        [
          'WITH RECURSIVE sampled(id) AS (SELECT id FROM book TABLESAMPLE SYSTEM(100)',
          'UNION ALL SELECT id FROM sampled WHERE false) SEARCH DEPTH FIRST BY id SET ordering',
          "UPDATE book SET title = 'fresh' WHERE id IN (SELECT id FROM sampled)"
        ]
      )
      assert_equal(%w[fresh fresh], stash.exec(titles).map { |row| row.fetch('title') })
    end
  end
end
