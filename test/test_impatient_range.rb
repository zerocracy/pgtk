# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/impatient'
require_relative '../lib/pgtk/pool'
require_relative 'test__helper'

class TestImpatientRange < Pgtk::Test
  def test_rejects_invalid_durations
    ['1', nil, false, -1, -0.001, Float::NAN, Float::INFINITY, Complex(1, 2), 2_147_483.648].each do |value|
      assert_includes(assert_raises(ArgumentError) { Pgtk::Impatient.new(Object.new, value) }.message, 'timeout')
    end
  end

  def test_accepts_the_postgresql_limit
    fake_pool do |pool|
      timed = Pgtk::Impatient.new(pool, Rational(2_147_483_647, 1000))
      timed.transaction do |txn|
        settings = txn.exec(
          "SELECT setting FROM pg_settings WHERE name IN ('statement_timeout', 'idle_in_transaction_session_timeout')"
        )
        assert_equal(%w[2147483647 2147483647], settings.map { |row| row.fetch('setting') })
      end
    end
  end

  def test_preserves_the_one_millisecond_minimum
    [0, 0.0001].each do |value|
      statements = []
      pool = Object.new
      pool.define_singleton_method(:transaction) { |&block| block.call(self) }
      pool.define_singleton_method(:exec) { |sql| statements << sql }
      Pgtk::Impatient.new(pool, value).exec('SELECT 1')
      assert_equal(['SET LOCAL statement_timeout = 1', 'SELECT 1'], statements)
    end
  end
end
