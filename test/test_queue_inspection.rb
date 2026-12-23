# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative 'test__helper'

class TestQueueInspection < Pgtk::Test
  def test_reenters_queue_during_inspection
    queue = Pgtk::Pool::IterableQueue.new(2, 1)
    queue.push(:first)
    queue.push(:second)
    assert_equal([[:first, 2], [:second, 2]], queue.map { |item| [item, queue.size] })
  end

  def test_enumerates_only_the_original_slots
    queue = Pgtk::Pool::IterableQueue.new(2, 1)
    queue.push(:first)
    snapshot = queue.map
    assert_equal(1, snapshot.size)
    queue.push(:second)
    assert_equal([:first], snapshot.to_a)
    assert_equal(%i[first second], queue.map.to_a)
  end

  def test_checks_out_a_connection_during_a_dump
    fake_config do |file|
      conn = Pgtk::Wire::Yaml.new(file).connection
      pool = Pgtk::Pool.new(Struct.new(:connection).new(conn), max: 1)
      pool.start!
      pid = conn.backend_pid
      observer =
        lambda do
          assert_equal(pid.to_s, pool.exec('SELECT pg_backend_pid() AS pid').first.fetch('pid'))
          pid
        end
      conn.stub(:backend_pid, observer) do
        assert_includes(pool.dump, "##{pid}")
      end
    ensure
      conn&.close
    end
  end
end
