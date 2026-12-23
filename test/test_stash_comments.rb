# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashComments < Pgtk::Test
  def test_preserves_filters_after_line_comments
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('A'), ('B')")
      stash = Pgtk::Stash.new(pool)
      ["\n", "\r", "\r\n"].each do |ending|
        sql = "SELECT title FROM book -- only B#{ending} WHERE title = 'B'"
        assert_equal([{ 'title' => 'B' }], stash.exec(sql))
        assert_same(stash.exec(sql), stash.exec(sql))
      end
    end
  end

  def test_keeps_writes_scoped_and_expires_cached_rows
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('A'), ('B')")
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT title FROM book ORDER BY id'
      assert_equal(%w[A B], stash.exec(query).map { |row| row['title'] })
      stash.exec("UPDATE book SET title = 'C' -- adjust one row\n WHERE title = 'A'")
      assert_equal(%w[C B], stash.exec(query).map { |row| row['title'] })
    end
  end

  def test_tracks_tables_after_a_comment
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('A')")
      stash = Pgtk::Stash.new(pool)
      query = ["SELECT title FROM -- table\n", 'book WHERE title = $1']
      assert_equal([{ 'title' => 'A' }], stash.exec(query, ['A']))
      assert_same(stash.exec(query, ['A']), stash.exec(query, ['A']))
      stash.exec("UPDATE -- target\n book SET title = 'B'")
      assert_empty(stash.exec(query, ['A']))
    end
  end

  def test_distinguishes_markers_in_quoted_text
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('A')")
      stash = Pgtk::Stash.new(pool)
      sql = <<~SQL
        SELECT '-- text' AS "-- note", $body$-- body$body$ AS value
        /* keep /* -- */ this */ FROM book -- sort
        ORDER BY id
      SQL
      assert_equal(pool.exec(sql), stash.exec(sql))
      assert_same(stash.exec(sql), stash.exec(sql))
    end
  end
end
