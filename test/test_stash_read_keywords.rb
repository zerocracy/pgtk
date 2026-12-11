# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashReadKeywords < Pgtk::Test
  def test_caches_reads_with_literal_write_words
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('original')")
      stash = Pgtk::Stash.new(pool)
      before = stash.exec('SELECT title FROM book')
      [
        "SELECT ' UPDATE book  SET title' AS note FROM book",
        'SELECT $tag$ DELETE FROM book $tag$ AS note FROM book',
        'SELECT title AS " UPDATE book " FROM book',
        'SELECT title /* before /* DELETE FROM book */ after */ FROM book'
      ].each do |query|
        rows = stash.exec(query)
        assert_equal(pool.exec(query), rows)
        assert_same(rows, stash.exec(query))
        assert_same(before, stash.exec('SELECT title FROM book'))
      end
    end
  end

  def test_preserves_writes_after_literal_mentions
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('original')")
      stash = Pgtk::Stash.new(pool)
      read = 'SELECT title FROM book'
      assert_equal('original', stash.exec(read).first.fetch('title'))
      stash.exec("SELECT ' UPDATE book '; UPDATE book SET title = 'changed'")
      assert_equal('changed', stash.exec(read).first.fetch('title'))
      constant = "SELECT ' DELETE FROM book  ' AS note"
      assert_equal(pool.exec(constant), stash.exec(constant))
    end
  end

  def test_keeps_volatile_reads_uncached
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('row')")
      pool.exec('CREATE SEQUENCE checkout')
      stash = Pgtk::Stash.new(pool)
      sequence = %q{SELECT "nextval"('checkout') AS n, ' UPDATE book ' AS note FROM book}
      assert_equal('1', stash.exec(sequence).first.fetch('n'))
      assert_equal('2', stash.exec(sequence).first.fetch('n'))
      clock = "SELECT CURRENT_TIMESTAMP AS stamp, ' UPDATE book ' AS note FROM book"
      refute_equal(stash.exec(clock).first.fetch('stamp'), stash.exec(clock).first.fetch('stamp'))
    end
  end

  def test_follows_every_read_dependency
    fake_pool do |pool|
      pool.exec('CREATE TABLE label (id int)')
      pool.exec('INSERT INTO label VALUES (1)')
      stash = Pgtk::Stash.new(pool)
      queries = [
        "SELECT book.title, ' UPDATE bird ' AS note FROM  book CROSS JOIN label ORDER BY book.title",
        "SELECT book.title, ' UPDATE bird ' AS note FROM public . book CROSS JOIN label ORDER BY book.title",
        "SELECT book.title, ' UPDATE bird ' AS note FROM label, book ORDER BY book.title",
        "SELECT book.title, ' UPDATE bird ' AS note FROM only book CROSS JOIN label ORDER BY book.title"
      ]
      queries.each { |query| assert_empty(stash.exec(query)) }
      stash.exec("INSERT INTO book (title) VALUES ('new')")
      queries.each { |query| assert_equal(pool.exec(query), stash.exec(query)) }
    end
  end
end
