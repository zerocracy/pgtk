# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/impatient'
require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/retry'
require_relative '../lib/pgtk/spy'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestQueryBlocks < Pgtk::Test
  def test_yields_live_results
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('one')")
      [
        Pgtk::Spy.new(pool), Pgtk::Retry.new(pool), Pgtk::Stash.new(pool),
        Pgtk::Impatient.new(pool, 5), Pgtk::Impatient.new(pool, 5, /book/)
      ].each do |decorator|
        decorator.exec(['SELECT $1::int AS n', 'FROM book'], [42]) do |rows|
          assert_instance_of(PG::Result, rows)
          rows.getvalue(0, 0)
        end.then { |value| assert_equal('42', value) }
      end
    end
  end

  def test_propagates_callback_errors
    fake_pool do |pool|
      calls = 0
      error = RuntimeError.new('callback failed')
      assert_raises(RuntimeError) do
        Pgtk::Retry.new(pool, attempts: 3).exec('SELECT 1') do
          calls += 1
          raise(error)
        end
      end.then { |raised| assert_same(error, raised) }
      assert_equal(1, calls)
    end
  end

  def test_refreshes_after_callback_failure
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT count(*) FROM book'
      assert_equal('0', stash.exec(query).first.fetch('count'))
      assert_raises(RuntimeError) do
        stash.exec("INSERT INTO book (title) VALUES ('inserted') RETURNING id") do |rows|
          assert_equal(1, rows.ntuples)
          raise(RuntimeError, 'callback failed after insert')
        end
      end
      assert_equal('1', stash.exec(query).first.fetch('count'))
    end
  end

  def test_retries_before_delivering_a_result
    fake_pool do |pool|
      calls = 0
      deliveries = 0
      fetch = pool.method(:exec)
      recovering =
        lambda do |*args, &consumer|
          calls += 1
          raise(PG::ConnectionBad, 'connection closed before dispatch') if calls == 1
          fetch.call(*args, &consumer)
        end
      pool.stub(:exec, recovering) do
        Pgtk::Retry.new(pool, attempts: 3).exec('SELECT $1::int4', [42], 1) do |result|
          deliveries += 1
          result.getvalue(0, 0)
        end.then { |value| assert_equal([42].pack('l>'), value) }
      end
      assert_equal(2, calls)
      assert_equal(1, deliveries)
    end
  end

  def test_preserves_a_callback_cancellation
    fake_pool do |pool|
      error = PG::QueryCanceled.new('the consumer cancelled')
      assert_raises(PG::QueryCanceled) do
        Pgtk::Impatient.new(pool, 5).exec('SELECT 1') { raise(error) }
      end.then { |raised| assert_same(error, raised) }
    end
  end

  def test_reports_a_timeout_before_delivery
    fake_pool do |pool|
      assert_raises(Pgtk::Impatient::TooSlow) do
        Pgtk::Impatient.new(pool, 0.03).exec('SELECT pg_sleep(0.3)') { flunk('timed-out query yielded a result') }
      end
    end
  end

  def test_offers_the_committed_write_to_its_consumer
    fake_pool(2) do |pool|
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT count(*) AS n FROM book'
      assert_equal('0', stash.exec(query).first.fetch('n'))
      stash.exec("INSERT INTO book (title) VALUES ('one') RETURNING id") do |rows|
        assert_equal(1, rows.ntuples)
        assert_equal('1', stash.exec(query).first.fetch('n'))
      end
    end
  end

  def test_yields_transaction_results
    fake_pool do |pool|
      binary = [42].pack('l>')
      [
        Pgtk::Stash.new(pool), Pgtk::Spy.new(pool), Pgtk::Retry.new(pool), Pgtk::Impatient.new(pool, 5)
      ].each do |decorator|
        decorator.transaction do |session|
          session.exec('SELECT $1::int4 AS n', [42], 1) do |result|
            assert_instance_of(PG::Result, result)
            result.getvalue(0, 0)
          end
        end.then { |value| assert_equal(binary, value) }
      end
    end
  end

  def test_preserves_callback_values
    fake_pool do |pool|
      value = Object.new
      def value.tap = :replacement
      sql = "INSERT INTO book (title) VALUES ('one') RETURNING id"
      decorators = [Pgtk::Stash.new(pool), Pgtk::Impatient.new(pool, 5), Pgtk::Spy.new(pool), Pgtk::Retry.new(pool)]
      decorators.each_with_index do |decorator, i|
        assert_same(value, decorator.exec(sql) { value })
        assert_same(value, decorator.transaction { |txn| txn.exec(sql) { value } })
        assert_equal((2 * (i + 1)).to_s, pool.exec('SELECT count(*) FROM book').first.fetch('count'))
      end
    end
  end
end
