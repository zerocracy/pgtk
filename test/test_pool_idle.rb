# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'delegate'
require_relative '../lib/pgtk/pool'
require_relative 'test__helper'

class TestPoolIdle < Pgtk::Test
  def test_rejects_invalid_idle_intervals
    [-1, -0.5, Float::NAN, Float::INFINITY, Complex(1, 2), '60', true].each do |value|
      error = assert_raises(ArgumentError) { Pgtk::Pool.new(nil, idle: value) }
      assert_includes(error.message, 'idle')
      assert_includes(error.message, value.inspect)
    end
  end

  def test_rejects_the_setting_before_opening_a_slot
    fake_config do |file|
      wire = Pgtk::Wire::Yaml.new(file)
      proxy = SimpleDelegator.new(wire)
      opened = []
      proxy.define_singleton_method(:connection) do
        wire.connection.tap { |conn| opened << conn }
      end
      error = assert_raises(ArgumentError) { Pgtk::Pool.new(proxy, max: 1, idle: '60').start! }
      assert_empty(opened)
      assert_includes(error.message, 'idle')
      assert_includes(error.message, '60')
    ensure
      opened&.each(&:close)
    end
  end

  def test_preserves_disabled_and_immediate_probes
    fake_config do |file|
      [[nil, 0], [0, 1], [60.5, 0]].each do |duration, expected|
        conn = Pgtk::Wire::Yaml.new(file).connection
        pool = Pgtk::Pool.new(Struct.new(:connection).new(conn), max: 1, idle: duration)
        pool.start!
        probes = 0
        original = conn.method(:exec)
        observer =
          lambda do |sql, *args, &block|
            probes += 1 if sql == 'SELECT 1'
            original.call(sql, *args, &block)
          end
        conn.stub(:exec, observer) do
          assert_equal([{ 'n' => '42' }], pool.exec('SELECT 42 AS n'))
        end
        assert_equal(expected, probes)
      ensure
        conn&.close
      end
    end
  end
end
