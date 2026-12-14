# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashCursors < Pgtk::Test
  def test_advances_a_cursor_after_commit
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('A'), ('B')")
      pool.transaction do |session|
        session.exec('DECLARE page CURSOR WITH HOLD FOR SELECT title FROM book ORDER BY id')
      end
      stash = Pgtk::Stash.new(pool)
      query = 'FETCH NEXT FROM page'
      assert_equal([{ 'title' => 'A' }], stash.exec(query))
      assert_equal([{ 'title' => 'B' }], stash.exec(query))
      assert_empty(stash.exec(query))
      stash.exec('CLOSE page')
    end
  end

  def test_keeps_cursor_commands_on_the_session
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('A'), ('B')")
      Pgtk::Stash.new(pool).transaction do |session|
        session.exec(['DECLARE "my  page" SCROLL CURSOR FOR', 'SELECT title FROM book ORDER BY id'])
        session.exec('MoVe FORWARD 1 IN "my  page"')
        assert_equal([{ 'title' => 'B' }], session.exec('FETCH NEXT IN "my  page"'))
        session.exec('CLOSE "my  page"')
        session.exec('DECLARE "my  page" CURSOR FOR SELECT title FROM book ORDER BY id')
        assert_equal([{ 'title' => 'A' }], session.exec('FETCH NEXT IN "my  page"'))
        session.exec('CLOSE ALL')
      end
    end
  end
end
