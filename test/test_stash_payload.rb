# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashPayload < Pgtk::Test
  def test_measures_returned_text_in_bytes
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('chapter')")
      stash = Pgtk::Stash.new(pool)
      assert_includes(stash.dump, '0 bytes of cached result strings')
      query = 'SELECT repeat($1, 4096) AS payload, NULL AS absent FROM book'
      rows = stash.exec(query, ['é'])
      assert_equal(8192, rows.first.fetch('payload').bytesize)
      assert_includes(stash.dump, '8192 bytes of cached result strings')
      assert_same(rows, stash.exec(query, ['é']))
      assert_includes(stash.dump, '8192 bytes of cached result strings')
    end
  end

  def test_counts_shared_results_once
    fake_pool do |pool|
      shared = ['data']
      shared << shared
      state = {
        queries: {
          'first' => { 'p' => { ret: shared, used: Time.now, popularity: 1 } },
          'second' => { 'q' => { ret: { row: shared }, used: Time.now, popularity: 1 } }
        },
        tables: {}
      }
      assert_includes(Pgtk::Stash.new(pool, stash: state).dump, '4 bytes of cached result strings')
      assert_same(shared, state[:queries]['first']['p'][:ret].last)
    end
  end
end
