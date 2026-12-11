# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashViews < Pgtk::Test
  def test_refreshes_nested_views
    fake_pool do |pool|
      pool.exec('CREATE VIEW titles AS SELECT title FROM book')
      pool.exec('CREATE VIEW total AS SELECT count(*) AS n FROM titles')
      stash = started(pool)
      query = 'SELECT n FROM total'
      assert_equal('0', stash.exec(query).first.fetch('n'))
      assert_same(stash.exec(query), stash.exec(query))
      stash.exec("INSERT INTO book (title) VALUES ('one')")
      assert_equal('1', stash.exec(query).first.fetch('n'))
      stash.exec('DELETE FROM book')
      assert_equal('0', stash.exec(query).first.fetch('n'))
    end
  end

  def test_refreshes_join_views
    fake_pool do |pool|
      pool.exec('CREATE TABLE catalog (title text)')
      pool.exec('CREATE VIEW available AS SELECT b.title FROM book b JOIN catalog c USING (title)')
      pool.exec('CREATE VIEW unconnected AS SELECT 7 AS n')
      pool.exec("INSERT INTO book (title) VALUES ('one')")
      stash = started(pool)
      query = 'SELECT title FROM available'
      assert_empty(stash.exec(query))
      stash.exec("INSERT INTO catalog (title) VALUES ('one')")
      assert_equal([{ 'title' => 'one' }], stash.exec(query))
      stash.exec("UPDATE book SET title = 'other'")
      assert_empty(stash.exec(query))
      assert_same(stash.exec('SELECT n FROM unconnected'), stash.exec('SELECT n FROM unconnected'))
    end
  end

  private

  def started(pool)
    stash = Pgtk::Stash.new(pool, refill: nil, capping: nil, retirement: nil)
    stash.start!
    stash
  end
end
