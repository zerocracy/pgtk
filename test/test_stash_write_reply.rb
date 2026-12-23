# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'delegate'
require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashWriteReply < Pgtk::Test
  # Drop only the reply, after the real pool has committed the statement.
  class LostReply < SimpleDelegator
    def exec(query, *)
      super.tap do
        raise(PG::ConnectionBad, 'lost write reply') if query.start_with?('UPDATE', 'DELETE')
      end
    end
  end

  def test_expires_all_keys_of_the_written_table
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('old')")
      pool.exec('CREATE TABLE shelf (id INT)')
      stash = Pgtk::Stash.new(LostReply.new(pool))
      books = 'SELECT title FROM book WHERE title = $1'
      shelves = 'SELECT id FROM shelf'
      original = stash.exec(shelves)
      assert_empty(original)
      assert_equal([{ 'title' => 'old' }], stash.exec(books, ['old']))
      assert_empty(stash.exec(books, ['new']))
      error = assert_raises(PG::ConnectionBad) { stash.exec('UPDATE book SET title = $1', ['new']) }
      assert_equal('lost write reply', error.message)
      assert_nil(error.cause)
      assert_empty(stash.exec(books, ['old']))
      assert_equal([{ 'title' => 'new' }], stash.exec(books, ['new']))
      assert_same(original, stash.exec(shelves))
    end
  end

  def test_expires_rows_deleted_by_a_cascade
    fake_pool do |pool|
      pool.exec('CREATE TABLE shelf (id INT PRIMARY KEY)')
      pool.exec('CREATE TABLE item (shelf INT REFERENCES shelf ON DELETE CASCADE)')
      pool.exec('INSERT INTO shelf VALUES (1)')
      pool.exec('INSERT INTO item VALUES (1)')
      stash = Pgtk::Stash.new(LostReply.new(pool), capping: nil, refill: nil, retirement: nil)
      stash.start!
      query = 'SELECT shelf FROM item'
      assert_equal([{ 'shelf' => '1' }], stash.exec(query))
      assert_raises(PG::ConnectionBad) { stash.exec('DELETE FROM shelf') }
      assert_empty(stash.exec(query))
    end
  end

  def test_keeps_the_cache_after_a_rejected_statement
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT title FROM book'
      rows = stash.exec(query)
      assert_empty(rows)
      assert_raises(PG::UndefinedColumn) { stash.exec('UPDATE book SET missing = 1') }
      assert_same(rows, stash.exec(query))
    end
  end
end
