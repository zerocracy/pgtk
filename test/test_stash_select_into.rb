# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashSelectInto < Pgtk::Test
  def test_creates_each_table_in_postgresql
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT 7 AS id INTO TEMPORARY TABLE "My  Snapshot"'
      stash.exec(query)
      assert_equal([{ 'id' => '7' }], pool.exec('SELECT id FROM "My  Snapshot"'))
      assert_raises(PG::DuplicateTable) { stash.exec(query) }
    end
  end

  def test_invalidates_recreated_relations
    fake_pool do |pool|
      pool.exec('CREATE TABLE snapshot (id INT)')
      pool.exec('INSERT INTO snapshot VALUES (1)')
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT id FROM snapshot'
      assert_equal([{ 'id' => '1' }], stash.exec(query))
      pool.exec('DROP TABLE snapshot')
      create = 'WITH source AS (SELECT 2 AS id) SELECT id INTO UNLOGGED TABLE public."snapshot" FROM source'
      stash.exec(create)
      assert_equal([{ 'id' => '2' }], stash.exec(query))
      assert_raises(PG::DuplicateTable) { stash.exec(create) }
    end
  end

  def test_caches_literal_mentions
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      [
        "SELECT 'look INTO a table' AS note FROM book",
        'SELECT $tag$INTO TEMP TABLE other$tag$ AS "into" FROM book',
        'SELECT title /* example /* INTO TABLE */ target */ FROM book'
      ].each { |query| assert_same(stash.exec(query), stash.exec(query)) }
    end
  end

  def test_invalidates_data_modified_inside_the_cte
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('before')")
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT title FROM book'
      assert_equal('before', stash.exec(query).first.fetch('title'))
      stash.exec(
        ["WITH edited AS (UPDATE book SET title = 'after' RETURNING title)", 'SELECT title INTO report FROM edited']
      )
      assert_equal([{ 'title' => 'after' }], stash.exec(query))
      assert_equal([{ 'title' => 'after' }], pool.exec('SELECT title FROM report'))
      stash.exec('WITH removed AS (DELETE FROM book RETURNING title) SELECT title INTO archive FROM removed')
      assert_empty(stash.exec(query))
    end
  end
end
