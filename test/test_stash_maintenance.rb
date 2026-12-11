# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'timeout'
require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashMaintenance < Pgtk::Test
  def test_reports_periodic_failures
    fake_pool do |pool|
      log = Loog::Buffer.new
      stash = Pgtk::Stash.new(
        pool,
        stash: { queries: { 'broken entry' => nil }, tables: {} }, loog: log,
        capping: 0.1, retirement: 0.1, refill: 0.1
      )
      running(stash) do
        jobs = %w[capper retiree refiller]
        await { jobs.all? { |job| log.to_s.scan(/#{job}[^\n]*NoMethodError/).size >= 2 } }
        jobs.each { |job| assert_match(/#{job}[^\n]*NoMethodError/, log.to_s) }
      end
    end
  end

  def test_recovers_failed_refills
    fake_pool do |pool|
      log = Loog::Buffer.new
      stash = Pgtk::Stash.new(pool, loog: log, refill: 0.1, capping: nil, retirement: nil, threads: 1)
      query = 'SELECT number FROM sample'
      pool.exec('CREATE TABLE sample (number int)')
      assert_empty(stash.exec(query))
      stash.exec('INSERT INTO sample VALUES (42)')
      pool.exec('ALTER TABLE sample RENAME TO unavailable')
      running(stash) do
        await { log.to_s.include?('PG::UndefinedTable') }
        assert_match(/refill[^\n]*PG::UndefinedTable[^\n]*sample/, log.to_s)
        assert_includes(stash.dump, '1 stale queries in cache')
        pool.exec('ALTER TABLE unavailable RENAME TO sample')
        await { stash.dump.include?('0 stale queries in cache') }
        assert_equal([{ 'number' => '42' }], stash.exec(query))
      end
    end
  end

  private

  def running(stash)
    tasks = []
    execute = Concurrent::TimerTask.method(:execute)
    capture = ->(**opts, &work) { execute.call(**opts, &work).tap { |timer| tasks << timer } }
    Concurrent::TimerTask.stub(:execute, capture) { stash.start! }
    yield
  ensure
    tasks.each(&:shutdown)
    executor = stash.instance_variable_get(:@tpool)
    executor&.shutdown
    executor&.wait_for_termination(5)
  end

  def await
    Timeout.timeout(5) { sleep(0.02) until yield }
  end
end
