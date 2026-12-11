# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/spy'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashRowLock < Pgtk::Test
  def test_observes_row_locks_on_every_read
    fake_pool(3) do |pool|
      id = pool.exec("INSERT INTO book (title) VALUES ('reserved') RETURNING id").first.fetch('id')
      stash = Pgtk::Stash.new(pool)
      missing = []
      [
        'FOR UPDATE', 'for no key update', 'FOR SHARE', 'FOR KEY SHARE',
        'FOR KEY /* outer /* inner */ */ SHARE OF book'
      ].each do |clause|
        sql = "SELECT title FROM book WHERE id = $1 #{clause}"
        assert_equal('reserved', stash.exec(sql, [id]).first.fetch('title'))
        worker = nil
        holder, waiting =
          pool.transaction do |owner|
            owner.exec('SELECT id FROM book WHERE id = $1 FOR UPDATE', [id])
            pid = owner.exec('SELECT pg_backend_pid() AS pid').first.fetch('pid')
            worker = Thread.new { stash.exec(sql, [id]) }
            [pid, waiter(pool, worker, sql, pid)]
          end
        assert_equal('reserved', worker.value.first.fetch('title'))
        if waiting
          refute_equal(holder, waiting.fetch('pid'))
          assert_equal(holder, waiting.fetch('blocker'))
        else
          missing << clause
        end
      end
      assert_empty(missing, 'Every repeated locking read must wait for the holder')
    end
  end

  def test_caches_lock_words_in_data
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('seed')")
      seen = []
      stash = Pgtk::Stash.new(Pgtk::Spy.new(pool) { |sql, _| seen << sql })
      [
        ["SELECT 'literal FOR UPDATE text' AS value FROM book", [], 'literal FOR UPDATE text'],
        ['SELECT $tag$literal FOR  KEY SHARE text$tag$ AS value FROM book', [], 'literal FOR  KEY SHARE text'],
        ['SELECT $tag$literal $TAG$ FOR SHARE $tag$ AS value FROM book', [], 'literal $TAG$ FOR SHARE '],
        [%q(SELECT E'quote\' FOR UPDATE text' AS value FROM book), [], "quote' FOR UPDATE text"],
        ['SELECT title AS "FOR NO KEY UPDATE" FROM book', [], 'seed'],
        ["SELECT title -- FOR SHARE\n FROM book /* nested /* FOR UPDATE */ last */", [], 'seed'],
        ['SELECT $1::text AS value FROM book', ['FOR UPDATE'], 'FOR UPDATE']
      ].each do |sql, args, expected|
        seen.clear
        2.times { assert_equal(expected, stash.exec(sql, args).first.values.first) }
        assert_equal(1, seen.size)
      end
    end
  end

  def test_honors_nowait_and_skip_locked
    fake_pool(2) do |pool|
      id = pool.exec("INSERT INTO book (title) VALUES ('row') RETURNING id").first.fetch('id')
      stash = Pgtk::Stash.new(pool)
      sql = 'SELECT id FROM book WHERE id = $1 FOR KEY SHARE'
      nowait = "#{sql} NOWAIT"
      skipping = "#{sql} SKIP LOCKED"
      assert_equal(id, stash.exec(nowait, [id]).first.fetch('id'))
      assert_equal(id, stash.exec(skipping, [id]).first.fetch('id'))
      pool.transaction do |owner|
        owner.exec('SELECT id FROM book WHERE id = $1 FOR UPDATE', [id])
        assert_raises(PG::LockNotAvailable) { stash.exec(nowait, [id]) }
        assert_empty(stash.exec(skipping, [id]))
      end
      query = ['SELECT id FROM book WHERE id = $1 FOR -- lock', "\nKEY SHARE OF book"]
      assert_equal([Integer(id, 10)].pack('l>'), stash.exec(query, [id], 1) { |rows| rows.getvalue(0, 0) })
    end
  end

  def test_invalidates_after_writing_locked_rows
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      stash.exec("INSERT INTO book (title) VALUES ('seed')")
      count = 'SELECT count(*) AS n FROM book'
      assert_equal('1', stash.exec(count).first.fetch('n'))
      stash.exec('INSERT INTO book (title) SELECT title FROM book FOR SHARE')
      assert_equal('2', stash.exec(count).first.fetch('n'))
      stash.exec('insert into public."book" (title) SELECT title FROM book for share')
      assert_equal('4', stash.exec(count).first.fetch('n'))
      pool.exec('CREATE TABLE shelf (n int)')
      pool.exec('INSERT INTO shelf VALUES (1)')
      stash.exec('WITH changed AS (DELETE FROM ONLY book RETURNING id) SELECT n FROM shelf FOR SHARE')
      assert_equal('0', stash.exec(count).first.fetch('n'))
    end
  end

  private

  def waiter(pool, worker, sql, owner)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
    loop do
      row = pool.exec(
        'SELECT pid, (pg_blocking_pids(pid))[1] AS blocker FROM pg_stat_activity ' \
        'WHERE query = $1 AND $2::int = ANY(pg_blocking_pids(pid))', [sql, owner]
      ).first
      return row if row || worker.join(0.02) || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
    end
  end
end
