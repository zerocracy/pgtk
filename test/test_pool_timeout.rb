# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative 'test__helper'

class TestPoolTimeout < Pgtk::Test
  def test_rejects_invalid_waits
    [-1, Float::NAN, Float::INFINITY, Complex(1, 2), '1', nil].each do |wait|
      assert_raises(ArgumentError) { Pgtk::Pool.new(Object.new, timeout: wait) }.then do |error|
        assert_includes(error.message, 'timeout')
      end
    end
  end

  def test_preserves_immediate_checkout
    assert_raises(Pgtk::Pool::Busy) { Pgtk::Pool.new(Object.new, timeout: 0).exec('SELECT 1') }
    assert_instance_of(Pgtk::Pool, Pgtk::Pool.new(Object.new, timeout: Rational(1, 4)))
  end
end
