# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'delegate'
require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/retry'
require_relative 'test__helper'

class TestRetryEffects < Pgtk::Test
  def test_sends_one_notification_after_a_lost_reply
    sessions do |pool, other|
      other.exec('LISTEN changes')
      error = lost(pool, ['SELECT pg_catalog."pg_notify"', '/* deliver */ ($1, $2)'], %w[changes event])
      assert_equal('changes', other.wait_for_notify(1))
      assert_nil(other.wait_for_notify(0.1))
      assert_instance_of(PG::ConnectionBad, error)
      assert_equal('lost reply', error.message)
    end
  end

  def test_reports_an_escaped_function_call
    sessions do |pool, other|
      other.exec('LISTEN changes')
      error = lost(pool, %q{SELECT U&"pg!005fnotify" /* custom */ UESCAPE '!'('changes', 'event')})
      assert_equal('changes', other.wait_for_notify(1))
      assert_nil(other.wait_for_notify(0.1))
      assert_instance_of(PG::ConnectionBad, error)
      assert_equal('lost reply', error.message)
    end
  end

  def test_retries_a_read_with_a_function_like_alias
    fake_pool do |pool|
      ['AS pg_notify(v)', 'pg_advisory_lock(v)'].each do |name|
        assert_equal([{ 'v' => '1' }], interrupted(pool).exec("SELECT * FROM (VALUES (1)) #{name}"))
      end
    end
  end

  def test_acquires_a_session_lock_once
    sessions do |pool, other|
      error = lost(pool, 'SELECT PG_ADVISORY_LOCK($1)', [42])
      assert_equal('t', pool.exec('SELECT pg_advisory_unlock(42) AS ok').first.fetch('ok'))
      assert_equal('t', other.exec('SELECT pg_try_advisory_lock(42) AS free').first.fetch('free'))
      assert_instance_of(PG::ConnectionBad, error)
      assert_equal('lost reply', error.message)
    end
  end

  def test_does_not_release_another_hold
    sessions do |pool, other|
      2.times { pool.exec('SELECT pg_advisory_lock_shared(1, 2)') }
      error = lost(pool, "SELECT pg_advisory_unlock_shared -- release\n (1, 2)")
      assert_equal('f', other.exec('SELECT pg_try_advisory_lock(1, 2) AS free').first.fetch('free'))
      assert_instance_of(PG::ConnectionBad, error)
      assert_equal('lost reply', error.message)
    end
  end

  def test_retries_text_that_looks_like_a_function
    fake_pool do |pool|
      query = <<~SQL
        SELECT 'pg_notify(' AS msg, 'U&"' AS note, $tag$pg_advisory_lock(42)$tag$ AS "pg_notify("
        /* nested /* pg_notify( */ */ -- pg_try_advisory_lock_shared(
      SQL
      assert_equal(pool.exec(query), interrupted(pool).exec(query))
    end
  end

  def test_retries_before_dispatch
    sessions do |pool, other|
      other.exec('LISTEN changes')
      interrupted(pool, busy: true).exec("SELECT pg_notify('changes', 'event')")
      assert_equal('changes', other.wait_for_notify(1))
      assert_nil(other.wait_for_notify(0.1))
    end
  end

  private

  def sessions
    fake_config do |file|
      wire = Pgtk::Wire::Yaml.new(file)
      pool = Pgtk::Pool.new(wire, max: 1)
      pool.start!
      other = wire.connection
      yield(pool, other)
    ensure
      other&.close
    end
  end

  def lost(pool, sql, params = [])
    interrupted(pool).exec(sql, params)
    nil
  rescue PG::ConnectionBad => e
    e
  end

  def interrupted(pool, busy: false)
    proxy = SimpleDelegator.new(pool)
    first = true
    proxy.define_singleton_method(:exec) do |*args|
      next pool.exec(*args) unless first
      first = false
      raise(Pgtk::Pool::Busy, 'no checkout') if busy
      pool.exec(*args)
      raise(PG::ConnectionBad, 'lost reply')
    end
    Pgtk::Retry.new(proxy)
  end
end
