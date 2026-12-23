# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashPrepared < Pgtk::Test
  BOOKS = 'SELECT title FROM book ORDER BY id'

  def test_expires_prepared_writes
    fake_pool do |pool|
      pool.exec('PREPARE add_book(text) AS INSERT INTO book (title) VALUES ($1)')
      stash = Pgtk::Stash.new(pool)
      assert_empty(stash.exec(BOOKS))
      2.times { stash.exec(['/* insert */ ExEcUtE', "add_book('A  B')"]) }
      assert_equal([{ 'title' => 'A  B' }] * 2, stash.exec(BOOKS))
      assert_same(stash.exec(BOOKS), stash.exec(BOOKS))
    end
  end

  def test_reuses_a_deallocated_name
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      statement = 'PREPARE books AS SELECT title FROM book'
      stash.exec(statement)
      stash.exec('DEALLOCATE books')
      stash.exec(statement)
      assert_empty(stash.exec('EXECUTE books'))
      query = "SELECT '; EXECUTE books' AS text FROM book /* ; PREPARE ignored */"
      assert_same(stash.exec(query), stash.exec(query))
    end
  end

  def test_expires_writes_at_commit
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      assert_empty(stash.exec(BOOKS))
      stash.transaction do |session|
        session.exec("PREPARE put AS INSERT INTO book (title) VALUES ('new')")
        session.exec('EXECUTE put')
        assert_equal([{ 'title' => 'new' }], session.exec(BOOKS))
      end
      assert_equal([{ 'title' => 'new' }], stash.exec(BOOKS))
    end
  end
end
