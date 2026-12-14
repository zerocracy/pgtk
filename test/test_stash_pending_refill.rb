# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashPendingRefill < Pgtk::Test
  def test_posts_each_stale_key_only_once
    fake_pool do |pool|
      query = 'SELECT title FROM book WHERE title = $1'
      stash = Pgtk::Stash.new(pool, threads: 1, capping: nil, refill: nil, retirement: nil)
      stash.start!
      %w[A B].each { |title| assert_empty(stash.exec(query, [title])) }
      stash.exec("INSERT INTO book (title) VALUES ('A'), ('B')")
      workers = stash.instance_variable_get(:@tpool)
      started = Concurrent::Event.new
      release = Concurrent::Event.new
      workers.post do
        started.set
        release.wait(10)
      end
      begin
        assert(started.wait(10))
        3.times { stash.__send__(:replenish, query) }
        assert_equal(2, workers.queue_length)
      ensure
        release.set
        workers.shutdown
        assert(workers.wait_for_termination(10))
      end
      %w[A B].each do |title|
        found = stash.exec(query, [title])
        assert_equal([{ 'title' => title }], found)
        assert_same(found, stash.exec(query, [title]))
      end
    end
  end

  def test_resumes_after_a_failed_job
    fake_pool do |pool|
      query = 'SELECT title FROM book'
      stash = Pgtk::Stash.new(pool, threads: 1, capping: nil, refill: nil, retirement: nil)
      stash.start!
      assert_empty(stash.exec(query))
      stash.exec("INSERT INTO book (title) VALUES ('A')")
      workers = stash.instance_variable_get(:@tpool)
      workers.stub(:post, false) { stash.__send__(:replenish, query) }
      pool.exec('ALTER TABLE book RENAME TO hidden')
      stash.__send__(:replenish, query)
      done = Concurrent::Event.new
      workers.post { done.set }
      assert(done.wait(10))
      pool.exec('ALTER TABLE hidden RENAME TO book')
      stash.__send__(:replenish, query)
      workers.shutdown
      assert(workers.wait_for_termination(10))
      found = stash.exec(query)
      assert_equal([{ 'title' => 'A' }], found)
      assert_same(found, stash.exec(query))
    end
  end
end
