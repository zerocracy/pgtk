# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative 'test__helper'

class TestPoolSlot < Pgtk::Test
  PID = 'SELECT pg_backend_pid() AS pid'

  def test_preserves_other_borrowed_backends
    fake_pool(2) do |pool|
      first, second =
        pool.transaction do |active|
          held = active.exec(PID).first.fetch('pid')
          previous = pool.exec(PID).first.fetch('pid')
          refute_equal(held, previous)
          assert_raises(PG::DivisionByZero) { pool.exec('SELECT 1 / 0') }
          replacement = pool.exec(PID).first.fetch('pid')
          refute_equal(previous, replacement)
          dump = pool.dump
          assert_match(/##{held} .* INTRANS\b/, dump)
          assert_match(/##{replacement} .* IDLE\b/, dump)
          refute_match(/##{previous}\b/, dump)
          [held, replacement]
        end
      assert_equal([first, second].sort, Array.new(2) { pool.exec(PID).first.fetch('pid') }.sort)
    end
  end

  def test_recovers_from_failed_renewal
    fake_config do |file|
      wire = Pgtk::Wire::Yaml.new(file)
      pool = Pgtk::Pool.new(wire, max: 2, log: Loog::NULL)
      pool.start!
      pool.transaction do |active|
        held = active.exec(PID).first.fetch('pid')
        old = pool.exec(PID).first.fetch('pid')
        refute_equal(held, old)
        wire.stub(:connection, -> { raise(IOError, 'reconnect failed') }) do
          assert_raises(PG::DivisionByZero) { pool.exec('SELECT 1 / 0') }
          assert_raises(IOError) { pool.exec('SELECT 1') }
        end
        fresh = pool.exec(PID).first.fetch('pid')
        refute_equal(old, fresh)
        dump = pool.dump
        assert_match(/##{held} .* INTRANS\b/, dump)
        assert_match(/##{fresh} .* IDLE\b/, dump)
        assert_equal(held, active.exec(PID).first.fetch('pid'))
      end
    end
  end

  def test_matches_borrowed_objects_by_identity
    queue = Pgtk::Pool::IterableQueue.new(2, 0)
    one, two, renewed = Array.new(3) { +'same' }
    queue.push(one)
    queue.push(two)
    assert_same(one, queue.pop)
    assert_same(two, queue.pop)
    assert_raises(StandardError) { queue.push(one, replaced: two) }
    assert_raises(Pgtk::Pool::Busy) { queue.pop }
    assert_same(one, queue.map(&:itself).first)
    assert_same(two, queue.map(&:itself).last)
    queue.push(one)
    queue.push(two)
    assert_same(one, queue.pop)
    assert_same(two, queue.pop)
    assert_raises(Pgtk::Pool::Busy) { queue.pop }
    queue.push(renewed, replaced: two)
    assert_same(one, queue.map(&:itself).first)
    assert_same(renewed, queue.pop)
    assert_raises(Pgtk::Pool::Busy) { queue.pop }
    queue.push(one)
    queue.push(renewed)
    assert_same(one, queue.pop)
    assert_same(renewed, queue.pop)
  end

  def test_rejects_unowned_returns
    queue = Pgtk::Pool::IterableQueue.new(2, 0)
    original = Object.new
    queue.push(original)
    assert_same(original, queue.pop)
    assert_raises(StandardError) { queue.push(Object.new, replaced: Object.new) }
    queue.push(original)
    assert_equal(1, queue.size)
    assert_raises(StandardError) { queue.push(original) }
    assert_same(original, queue.pop)
    second = Object.new
    queue.push(second)
    assert_same(second, queue.pop)
    assert_raises(StandardError) { queue.push(Object.new) }
    assert_raises(Pgtk::Pool::Busy) { queue.pop }
  end
end
