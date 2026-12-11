# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashHit < Pgtk::Test
  def test_returns_an_evicted_hit
    fake_pool do |pool|
      entrance = Concurrent::ReentrantReadWriteLock.new
      stash = Pgtk::Stash.new(pool, entrance:)
      query = 'SELECT count(*) FROM book'
      result = stash.exec(query)
      lock = entrance.method(:with_write_lock)
      evict =
        lambda do |&operation|
          lock.call { stash.__send__(:evict, query) }
          lock.call(&operation)
        end
      entrance.stub(:with_write_lock, evict) { assert_same(result, stash.exec(query)) }
      refute_same(result, stash.exec(query))
    end
  end

  def test_reports_new_entries
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      report = nil
      record = stash.method(:bump)
      inspect =
        lambda do |*args|
          report = stash.dump
          record.call(*args)
        end
      stash.stub(:bump, inspect) { stash.exec('SELECT count(*) FROM book') }
      assert_includes(report, 'SELECT count(*) FROM book')
    end
  end

  def test_preserves_replacement_statistics
    fake_pool do |pool|
      data = { queries: {}, tables: {} }
      entrance = Concurrent::ReentrantReadWriteLock.new
      stash = Pgtk::Stash.new(pool, stash: data, entrance:)
      query = 'SELECT count(*) FROM book'
      original = stash.exec(query)
      lock = entrance.method(:with_write_lock)
      replacement = nil
      replacing = false
      replace =
        lambda do |&operation|
          unless replacing
            replacing = true
            lock.call { stash.__send__(:evict, query) }
            replacement = stash.exec(query)
          end
          lock.call(&operation)
        end
      entrance.stub(:with_write_lock, replace) { assert_same(original, stash.exec(query)) }
      refute_same(original, replacement)
      assert_equal(1, data[:queries][query][''][:popularity])
    end
  end

  def test_reads_legacy_statistics
    fake_pool do |pool|
      query = 'SELECT count(*) FROM book'
      entry = { ret: pool.exec(query), params: [], result: 0, used: Time.now, stale: Time.now }
      stash = Pgtk::Stash.new(pool, stash: { queries: { query => { '' => entry } }, tables: { 'book' => [query] } })
      assert_includes(stash.dump, query)
      assert_equal([query], stash.__send__(:ranked))
      refute(entry.key?(:popularity))
    end
  end
end
