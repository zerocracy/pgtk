# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashVolatile < Pgtk::Test
  def test_reads_the_date_after_a_timezone_change
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('calendar')")
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT CURRENT_DATE AS today FROM book'
      dates =
        ["INTERVAL '-12:00' HOUR TO MINUTE", "INTERVAL '+14:00' HOUR TO MINUTE"].map do |zone|
          pool.exec("SET TIME ZONE #{zone}")
          today = pool.exec(query).first.fetch('today')
          assert_equal(today, stash.exec(query).first.fetch('today'))
          today
        end
      refute_equal(dates.first, dates.last)
      refute_includes(stash.dump, query)
    end
  end

  def test_draws_the_next_random_value_on_each_read
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('draw')")
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT pg_catalog."random"() AS draw FROM book'
      pool.exec('SELECT setseed(0.25)')
      draws = Array.new(2) { pool.exec(query).first.fetch('draw') }
      refute_equal(draws.first, draws.last)
      pool.exec('SELECT setseed(0.25)')
      assert_equal(draws, Array.new(2) { stash.exec(query).first.fetch('draw') })
      refute_includes(stash.dump, query)
    end
  end

  def test_caches_literals_and_column_aliases
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('constant')")
      stash = Pgtk::Stash.new(pool)
      query = %q{SELECT 'test ''random()'' CURRENT_DATE' AS random_value, title AS "current_timestamp" FROM book}
      assert_equal(pool.exec(query), stash.exec(query))
      stash.exec(query)
      assert_includes(stash.dump, query)
    end
  end

  def test_evaluates_available_random_generators
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('draw')")
      stash = Pgtk::Stash.new(pool)
      functions =
        pool.exec(
          "SELECT proname FROM pg_catalog.pg_proc WHERE pronamespace = 'pg_catalog'::regnamespace " \
          "AND proname IN ('random_normal', 'uuidv4', 'uuidv7')"
        ).map { |row| "pg_catalog.#{row.fetch('proname')}()" }
      functions.push(%q{pg_catalog.U&"r\0061ndom"()})
      functions.uniq.each do |function|
        query = "SELECT #{function} AS draw FROM book"
        refute_equal(stash.exec(query).first.fetch('draw'), stash.exec(query).first.fetch('draw'), function)
        refute_includes(stash.dump, query)
      end
    end
  end
end
