# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashSchemas < Pgtk::Test
  def test_invalidates_unqualified_reads
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('old')")
      stash = Pgtk::Stash.new(pool)
      plain = 'SELECT title FROM book'
      qualified = 'SELECT title FROM public.book'
      assert_equal([{ 'title' => 'old' }], stash.exec(plain))
      stash.exec("UPDATE public.book SET title = 'new'")
      assert_equal([{ 'title' => 'new' }], stash.exec(plain))
      assert_same(stash.exec(qualified), stash.exec(qualified))
      stash.exec("UPDATE book SET title = 'final'")
      assert_equal([{ 'title' => 'final' }], stash.exec(qualified))
      assert_equal([{ 'title' => 'final' }], stash.exec('SELECT "title"FROM public.book'))
    end
  end

  def test_tracks_quoted_schema_names
    fake_pool do |pool|
      pool.exec('CREATE SCHEMA "Other.Scope"')
      pool.exec('CREATE TABLE "Other.Scope"."Book  Editions" (volume INT)')
      pool.exec('CREATE TABLE "Other.Scope"."Book Editions" (volume INT)')
      pool.exec('INSERT INTO "Other.Scope"."Book  Editions" VALUES (1)')
      pool.exec('INSERT INTO "Other.Scope"."Book Editions" VALUES (7)')
      pool.exec("INSERT INTO book (title) VALUES ('steady')")
      stash = Pgtk::Stash.new(pool)
      queries = [
        'SELECT volume FROM public.book JOIN"Other.Scope"."Book  Editions" ON true',
        'SELECT volume FROM public.book JOIN ONLY("Other.Scope"."Book  Editions") ON true'
      ]
      queries.each { |q| assert_equal([{ 'volume' => '1' }], stash.exec(q)) }
      stash.exec('UPDATE "Other.Scope"."Book  Editions" SET volume = 2')
      queries.each { |q| assert_equal([{ 'volume' => '2' }], stash.exec(q)) }
      assert_equal([{ 'volume' => '7' }], stash.exec('SELECT volume FROM "Other.Scope"."Book Editions"'))
    end
  end

  def test_tracks_mixed_case_statements
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      stash.exec("insert into PUBLIC.BoOk (title) values ('first')")
      query = "select title, 'an update command' as description from public.bOOk"
      assert_same(stash.exec(query), stash.exec(query))
      stash.exec("uPdAtE PuBlIc.BOOK SET title = 'second'")
      assert_equal('second', stash.exec(query).first.fetch('title'))
      nested = 'SELECT title FROM (SELECT title FROM PUBLIC . BOOK) AS available'
      assert_equal([{ 'title' => 'second' }], stash.exec(nested))
      stash.exec('delete from public.book')
      assert_empty(stash.exec(nested))
    end
  end

  def test_tracks_qualified_secondary_sources
    fake_pool do |pool|
      pool.exec('CREATE TABLE shelf (id INT)')
      pool.exec('INSERT INTO shelf VALUES (1)')
      pool.exec("INSERT INTO book (title) VALUES ('initial')")
      stash = Pgtk::Stash.new(pool)
      queries = [
        'SELECT ext.title FROM shelf AS s, public.book ext',
        'SELECT ext.title FROM shelf,public.book ext',
        'SELECT ext.title FROM shelf JOIN public.book* ext ON true',
        'SELECT ext.title FROM shelf JOIN shelf other ON true, public.book ext'
      ]
      queries.each { |q| assert_equal([{ 'title' => 'initial' }], stash.exec(q)) }
      stash.exec("UPDATE public.book SET title = 'changed'")
      queries.each { |q| assert_equal([{ 'title' => 'changed' }], stash.exec(q)) }
    end
  end
end
