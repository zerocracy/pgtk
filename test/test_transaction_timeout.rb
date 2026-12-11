# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/impatient'
require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/retry'
require_relative 'test__helper'

class TestTransactionTimeout < Pgtk::Test
  def test_rolls_back_timed_out_statements
    fake_pool do |pool|
      calls = 0
      error =
        assert_raises(Pgtk::Impatient::TooSlow) do
          Pgtk::Retry.new(Pgtk::Impatient.new(pool, 0.15)).transaction do |txn|
            calls += 1
            txn.exec('INSERT INTO book (title) VALUES ($1)', ['rolled back'])
            txn.exec('SELECT pg_sleep($1)', [2]) { flunk('cancelled statement delivered a result') }
          end
        end
      assert_instance_of(PG::QueryCanceled, error.cause)
      assert_includes(error.message, '0.15')
      assert_equal(1, calls)
      assert_equal('0', pool.exec('SELECT count(*) FROM book').first.fetch('count'))
    end
  end

  def test_preserves_caller_cancellations
    fake_pool do |pool|
      cancellation =
        assert_raises(PG::QueryCanceled) do
          pool.exec("DO $$ BEGIN RAISE SQLSTATE '57014' USING MESSAGE = 'application cancellation'; END $$")
        end
      timed = Pgtk::Impatient.new(pool, 2)
      assert_raises(PG::QueryCanceled) do
        timed.transaction do |txn|
          txn.exec("INSERT INTO book (title) VALUES ('rolled back')")
          raise(cancellation)
        end
      end.then { |raised| assert_same(cancellation, raised) }
      assert_raises(PG::QueryCanceled) do
        timed.transaction { |txn| txn.exec('SELECT 1') { raise(cancellation) } }
      end.then { |raised| assert_same(cancellation, raised) }
      assert_equal('0', pool.exec('SELECT count(*) FROM book').first.fetch('count'))
    end
  end

  def test_preserves_transaction_results
    fake_pool do |pool|
      timed = Pgtk::Impatient.new(pool, 2)
      timed.transaction do |txn|
        txn.exec(['SELECT $1::int4', 'AS number'], [42], 1) do |rows|
          assert_instance_of(PG::Result, rows)
          rows.getvalue(0, 0)
        end
      end.then { |value| assert_equal([42].pack('l>'), value) }
      assert_raises(PG::UndefinedTable) do
        timed.transaction { |txn| txn.exec('SELECT * FROM nonexistent_table') }
      end
    end
  end
end
