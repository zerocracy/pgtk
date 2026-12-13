# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/impatient'
require_relative 'test__helper'

class TestImpatientMilliseconds < Pgtk::Test
  def test_preserves_millisecond_deadlines
    {
      1.001 => 1001, 2.006 => 2006, 0.0001 => 1, 1.0019 => 1001, 5 => 5000, Rational(1, 2) => 500
    }.each do |seconds, milliseconds|
      statements = []
      pool = Object.new
      pool.define_singleton_method(:transaction) { |&block| block.call(self) }
      pool.define_singleton_method(:exec) { |sql| statements << sql }
      timed = Pgtk::Impatient.new(pool, seconds)
      timed.exec('SELECT 1')
      timed.transaction { |txn| txn.exec('SELECT 2') }
      assert_equal(
        [
          "SET LOCAL statement_timeout = #{milliseconds}",
          'SELECT 1',
          "SET LOCAL statement_timeout = #{milliseconds}",
          "SET LOCAL idle_in_transaction_session_timeout = #{milliseconds}",
          'SELECT 2'
        ], statements, seconds.to_s
      )
    end
  end
end
