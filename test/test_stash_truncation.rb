# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashTruncation < Pgtk::Test
  def test_invalidates_all_explicit_targets
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('retained')")
      pool.exec('CREATE TABLE shelf (id SERIAL PRIMARY KEY)')
      pool.exec('INSERT INTO shelf DEFAULT VALUES')
      pool.exec('CREATE TABLE edition (id INT)')
      stash = Pgtk::Stash.new(pool)
      books = 'SELECT title FROM book'
      shelves = 'SELECT id FROM shelf'
      editions = 'SELECT id FROM edition'
      assert_equal('retained', stash.exec(books).first.fetch('title'))
      assert_equal('1', stash.exec(shelves).first.fetch('id'))
      stable = stash.exec(editions)
      assert_empty(stable)
      stash.exec('TRUNCATE book, shelf')
      assert_empty(stash.exec(books))
      assert_empty(stash.exec(shelves))
      assert_same(stable, stash.exec(editions))
    end
  end

  def test_restarts_qualified_relations
    fake_pool do |pool|
      pool.exec('CREATE TABLE shelf (id SERIAL PRIMARY KEY)')
      pool.exec('INSERT INTO shelf DEFAULT VALUES')
      pool.exec("INSERT INTO book (title) VALUES ('before')")
      stash = Pgtk::Stash.new(pool)
      queries = ['SELECT id FROM shelf', 'SELECT title FROM book']
      queries.each { |query| refute_empty(stash.exec(query)) }
      stash.exec(<<~SQL)
        /* caller /* owns */ this session */ truncate table
          public . "book"*, -- keep the separator on its own line
          only public.shelf restart identity restrict
      SQL
      queries.each { |query| assert_empty(stash.exec(query)) }
      pool.exec('INSERT INTO shelf DEFAULT VALUES')
      assert_equal('1', pool.exec('SELECT id FROM shelf').first.fetch('id'))
    end
  end

  def test_failed_truncate_keeps_cached_rows
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT title FROM book'
      rows = stash.exec(query)
      assert_empty(rows)
      assert_raises(PG::UndefinedTable) { stash.exec('TRUNCATE TABLE book, missing_table') }
      assert_same(rows, stash.exec(query))
    end
  end

  def test_tracks_parenthesized_targets
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('before')")
      pool.exec('CREATE TABLE shelf (id INT)')
      pool.exec('INSERT INTO shelf VALUES (1)')
      stash = Pgtk::Stash.new(pool)
      books = 'SELECT title FROM book'
      shelves = 'SELECT id FROM shelf'
      assert_equal([{ 'title' => 'before' }], stash.exec(books))
      assert_equal([{ 'id' => '1' }], stash.exec(shelves))
      stash.exec("TRUNCATE shelf; UPDATE book SET title = 'updated'")
      assert_equal([{ 'title' => 'updated' }], stash.exec(books))
      stash.exec('INSERT INTO shelf VALUES (2)')
      refute_empty(stash.exec(shelves))
      stash.exec('TRUNCATE shelf; SELECT $tag$; TRUNCATE other;$tag$; TRUNCATE ONLY(shelf), ONLY ( public.book )')
      assert_empty(stash.exec(books))
      assert_empty(stash.exec(shelves))
    end
  end
end
