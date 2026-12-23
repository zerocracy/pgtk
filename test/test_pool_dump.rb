# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative 'test__helper'

class TestPoolDump < Pgtk::Test
  def test_dumps_borrowed_connections
    fake_pool(2) do |pool|
      pool.transaction do |first|
        version = first.exec('SHOW server_version').first.fetch('server_version').split.first
        pool.transaction do |second|
          pids = [first, second].map { |session| session.exec('SELECT pg_backend_pid() AS pid').first.fetch('pid') }
          report = pool.dump
          assert_includes(report, "PgSQL version: #{version}")
          assert_includes(report, '2 connections:')
          pids.each { |pid| assert_match(/##{pid} .* INTRANS/, report) }
          assert_equal(version, pool.version)
          assert_equal('42', second.exec('SELECT 42 AS value').first.fetch('value'))
        end
      end
    end
  end

  def test_dumps_unstarted_pools
    fake_config do |file|
      pool = Pgtk::Pool.new(Pgtk::Wire::Yaml.new(file), max: 1, timeout: 0.1)
      assert_equal(
        ['Pgtk::Pool', "  Pgtk version: #{Pgtk::VERSION}", '  PgSQL version: unknown', '  0 connections:'],
        pool.dump.lines.map(&:chomp)
      )
      pool.start!
      expected = pool.exec('SHOW server_version').first.fetch('server_version').split.first
      assert_includes(pool.dump, "PgSQL version: #{expected}")
      assert_equal(expected, pool.version)
    end
  end

  def test_dumps_closed_slots
    fake_pool do |pool|
      pool.exec('SELECT 13 AS marker')
      pool.instance_variable_get(:@pool).map(&:close)
      report = pool.dump
      assert_includes(report, 'PgSQL version: unknown')
      assert_includes(report, '1 connections:')
      assert_includes(report, 'last query: SELECT 13 AS marker')
      assert_equal('42', pool.exec('SELECT 42 AS answer').first.fetch('answer'))
      assert_includes(pool.dump, "PgSQL version: #{pool.version}")
    end
  end

  def test_reads_idle_connection_metadata
    fake_pool do |pool|
      expected = pool.exec('SHOW server_version').first.fetch('server_version').split.first
      queue = pool.instance_variable_get(:@pool)
      queue.stub(:pop, -> { flunk('diagnostic output tried to check out a connection') }) do
        assert_includes(pool.dump, "PgSQL version: #{expected}")
        assert_equal(expected, pool.version)
      end
    end
  end
end
