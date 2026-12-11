# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashExternal < Pgtk::Test
  def test_reads_externally_written_rows
    fake_pool do |pool|
      pool.exec('CREATE TABLE shelf (id INT)')
      pool.exec('INSERT INTO shelf VALUES (1)')
      pool.exec("INSERT INTO book (title) VALUES ('first')")
      stash = Pgtk::Stash.new(pool, volatile: [:book])
      queries = [
        'SELECT title FROM book',
        'SELECT title FROM shelf JOIN public."book" ON true',
        'SELECT title FROM shelf, public.Book',
        'SELECT title FROM shelf JOIN ONLY public.book ON true'
      ]
      queries.each { |q| assert_equal(['first'], stash.exec(q).map { |r| r.fetch('title') }) }
      pool.exec("UPDATE book SET title = 'second'")
      queries.each { |q| assert_equal(['second'], stash.exec(q).map { |r| r.fetch('title') }) }
    end
  end

  def test_preserves_unrelated_cached_reads
    fake_pool do |pool|
      pool.exec('CREATE TABLE shelf (book TEXT)')
      pool.exec("INSERT INTO shelf VALUES ('book')")
      stash = Pgtk::Stash.new(pool, volatile: ['book'])
      q = "SELECT book AS title FROM shelf WHERE book = 'FROM book'"
      assert_same(stash.exec(q), stash.exec(q))
      ordinary = Pgtk::Stash.new(pool)
      query = 'SELECT title FROM book'
      assert_same(ordinary.exec(query), ordinary.exec(query))
    end
  end

  def test_reads_quoted_relations_next_to_keywords
    fake_pool do |pool|
      pool.exec('CREATE TABLE shelf (id INT)')
      pool.exec('INSERT INTO shelf VALUES (1)')
      pool.exec('CREATE TABLE "edi""tor" (id INT)')
      pool.exec('INSERT INTO "edi""tor" VALUES (1)')
      stash = Pgtk::Stash.new(pool, volatile: ['edi"tor'])
      queries =
        ['JOIN"edi""tor" ext', 'JOIN ONLY(public."edi""tor") ext'].map do |source|
          "SELECT ext.id FROM shelf #{source} ON true"
        end
      queries.each { |q| assert_equal([{ 'id' => '1' }], stash.exec(q)) }
      pool.exec('UPDATE "edi""tor" SET id = 2')
      queries.each { |q| assert_equal([{ 'id' => '2' }], stash.exec(q)) }
    end
  end

  def test_preserves_spaces_in_table_names
    fake_pool do |pool|
      pool.exec('CREATE TABLE "editor  shelf" (id INT)')
      pool.exec('CREATE TABLE "editor shelf" (id INT)')
      pool.exec('INSERT INTO "editor  shelf" VALUES (7)')
      pool.exec('INSERT INTO "editor shelf" VALUES (9)')
      stash = Pgtk::Stash.new(pool, volatile: ['editor  shelf'])
      query = ['SELECT id', 'FROM "editor  shelf"']
      assert_equal([{ 'id' => '7' }], stash.exec(query))
      pool.exec('UPDATE "editor  shelf" SET id = 8')
      assert_equal([{ 'id' => '8' }], stash.exec(query))
    end
  end

  def test_preserves_the_exclusion_in_transactions
    fake_pool(2) do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('old')")
      Pgtk::Stash.new(pool, volatile: ['book']).transaction do |tx|
        query = 'SELECT title FROM book'
        assert_equal([{ 'title' => 'old' }], tx.exec(query))
        pool.exec("UPDATE book SET title = 'new'")
        assert_equal([{ 'title' => 'new' }], tx.exec(query))
        true
      end
    end
  end
end
