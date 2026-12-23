# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/impatient'
require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/retry'
require_relative '../lib/pgtk/spy'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestImpatientFallback < Pgtk::Test
  STATE = "SELECT pg_backend_pid() AS pid, current_setting('statement_timeout') AS deadline"

  def test_restores_session_settings
    fake_pool do |pool|
      pool.exec("SET statement_timeout = '3s'")
      before = pool.exec(STATE).first
      timed = Pgtk::Impatient.new(pool, 0.1, /^SELECT/i, /^VACUUM/i, default: 0.8)
      assert_equal({ 'pid' => before.fetch('pid'), 'deadline' => '800ms' }, timed.exec(STATE).first)
      assert_equal('VACUUM', timed.exec('VACUUM ANALYZE book', [], &:cmd_status))
      assert_equal([42].pack('l>'), timed.exec(['SELECT $1::int4', 'AS n'], [42], 1) { |rows| rows.getvalue(0, 0) })
      assert_equal(before, pool.exec(STATE).first)
    end
  end

  def test_isolates_borrowed_connections
    fake_pool(2) do |pool|
      before = {}
      pool.session do |first|
        pool.session do |second|
          [first, second].zip(%w[2s 5s]).each do |bound, setting|
            bound.exec("SELECT set_config('statement_timeout', $1, false)", [setting])
            state = bound.exec(STATE).first
            before[state.fetch('pid')] = state.fetch('deadline')
          end
        end
      end
      first = Pgtk::Impatient.new(pool, 1, /^SELECT/, default: 0.8)
      second = Pgtk::Impatient.new(pool, 1, /^SELECT/, default: 1.3)
      first.exec(STATE) do |rows|
        outer = rows.first
        assert_equal('800ms', outer.fetch('deadline'))
        second.exec(STATE) do |nested|
          refute_equal(outer.fetch('pid'), nested.first.fetch('pid'))
          assert_equal('1300ms', nested.first.fetch('deadline'))
        end
      end
      states = Array.new(2) { pool.exec(STATE).first }
      assert_equal(before, states.to_h { |row| [row.fetch('pid'), row.fetch('deadline')] })
    end
  end

  def test_restores_settings_after_errors
    fake_pool do |pool|
      pool.exec("SET statement_timeout = '4s'")
      before = pool.exec(STATE).first
      timed = Pgtk::Impatient.new(pool, 2, /^SELECT/i, default: 0.08)
      assert_raises(Pgtk::Impatient::TooSlow) do
        timed.exec('SELECT pg_sleep(1)') { flunk('cancelled query produced a result') }
      end.then { |raised| assert_instance_of(PG::QueryCanceled, raised.cause) }
      assert_equal(before, pool.exec(STATE).first)
      assert_raises(PG::UndefinedTable) { timed.exec('SELECT * FROM missing_relation') }
      cancellation = PG::QueryCanceled.new('the result consumer cancelled')
      calls = 0
      assert_raises(PG::QueryCanceled) do
        timed.exec('SELECT 1') do
          calls += 1
          raise(cancellation)
        end
      end.then { |raised| assert_same(cancellation, raised) }
      assert_equal(1, calls)
      assert_equal(before, pool.exec(STATE).first)
    end
  end

  def test_preserves_default_and_zero
    fake_pool do |pool|
      pool.exec("SET statement_timeout = '200ms'")
      before = pool.exec(STATE).first
      pool.stub(:session, ->(*) { flunk('the default path borrowed a scoped session') }) do
        assert_equal(before, Pgtk::Impatient.new(pool, 0.02, /^SELECT/).exec(STATE).first)
      end
      untimed = Pgtk::Impatient.new(pool, 0.02, /^SELECT/, default: 0)
      assert_equal({ 'pid' => before.fetch('pid'), 'deadline' => '0' }, untimed.exec(STATE).first)
      assert_equal('42', untimed.exec('SELECT 42 AS n FROM pg_sleep(0.3)').first.fetch('n'))
      assert_equal(before, pool.exec(STATE).first)
    end
  end

  def test_keeps_decorated_writes_visible
    fake_pool do |pool|
      log = []
      stash = Pgtk::Stash.new(Pgtk::Spy.new(pool) { |sql, _| log << sql }, refill: nil, retirement: nil, capping: nil)
      pool.exec('CREATE TABLE excerpt (book_id int REFERENCES book(id) ON DELETE CASCADE)')
      stash.start!
      pool.exec("INSERT INTO book (title) VALUES ('first')")
      pool.exec('INSERT INTO excerpt SELECT id FROM book')
      query = 'SELECT count(*) AS n FROM excerpt'
      assert_equal('1', stash.exec(query).first.fetch('n'))
      setting = "SELECT current_setting('statement_timeout') AS n FROM book"
      assert_equal('0', stash.exec(setting).first.fetch('n'))
      assert_equal('2s', Pgtk::Impatient.new(stash, 1, /^SELECT/, default: 2).exec(setting).first.fetch('n'))
      assert_equal('0', stash.exec(setting).first.fetch('n'))
      Pgtk::Impatient.new(Pgtk::Retry.new(stash), 1, /^DELETE/, default: 2).exec('DELETE FROM book')
      assert_equal('0', stash.exec(query).first.fetch('n'))
      assert_equal(1, log.count('DELETE FROM book'))
    end
  end

  def test_rejects_invalid_deadlines
    [-0.1, Float::NAN, Float::INFINITY, 3_000_000, 1.0e308, '30'].each do |invalid|
      assert_raises(ArgumentError) { Pgtk::Impatient.new(nil, 1, /VACUUM/, default: invalid) }
    end
  end

  def test_recovers_an_aborted_session
    fake_pool do |pool|
      pool.exec("SET statement_timeout = '2s'")
      before = pool.exec(STATE).first
      assert_equal('2s', before.fetch('deadline'))
      timed = Pgtk::Impatient.new(pool, 1, /^BEGIN/, default: 3)
      assert_raises(PG::DivisionByZero) { timed.exec('BEGIN; SELECT 1 / 0') }
      assert_equal(before, pool.exec(STATE).first)
    end
  end

  def test_discards_broken_sessions
    fake_pool(2) do |pool|
      pool.session do |killer|
        failure = RuntimeError.new('the consumer failed')
        lost = nil
        timed = Pgtk::Impatient.new(pool, 1, /^SELECT/, default: 3)
        assert_raises(RuntimeError) do
          timed.exec('SELECT pg_backend_pid()') do |rows|
            lost = rows.getvalue(0, 0)
            killer.exec('SELECT pg_terminate_backend($1, 3000)', [lost])
            raise(failure)
          end
        end.then { |raised| assert_same(failure, raised) }
        replacement = pool.exec(STATE).first
        refute_equal(lost, replacement.fetch('pid'))
        assert_equal('0', replacement.fetch('deadline'))
      end
    end
  end
end
