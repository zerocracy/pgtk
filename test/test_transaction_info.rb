# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/spy'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestTransactionInfo < Pgtk::Test
  def test_reports_version_inside_a_decorated_session
    fake_pool do |pool|
      version = pool.version
      [Pgtk::Spy.new(pool), Pgtk::Stash.new(pool)].each do |source|
        source.transaction do |session|
          assert_equal(version, session.version)
          assert_includes(session.dump, "PgSQL version: #{version}")
        end
      end
    end
  end

  def test_inspects_the_borrowed_backend_without_sql
    fake_config do |file|
      conn = Pgtk::Wire::Yaml.new(file).connection
      pool = Pgtk::Pool.new(Struct.new(:connection).new(conn), max: 1, timeout: 0)
      pool.start!
      Pgtk::Spy.new(Pgtk::Stash.new(pool)).transaction do |session|
        conn.stub(:exec, ->(*) { flunk('Diagnostics sent a query') }) do
          text = session.dump
          assert_includes(text, 'Pgtk::Spy')
          assert_includes(text, 'Pgtk::Stash')
          assert_includes(text, "##{conn.backend_pid}")
          assert_equal(conn.parameter_status('server_version').split.first, session.version)
        end
      end
    ensure
      conn.close if conn && !conn.finished?
    end
  end

  def test_inspects_a_failed_transaction
    fake_pool do |pool|
      version = pool.version
      pid = pool.exec('SELECT pg_backend_pid() AS pid').first.fetch('pid')
      catch(:abort) do
        Pgtk::Spy.new(pool).transaction do |session|
          assert_raises(PG::UndefinedTable) { session.exec('SELECT * FROM missing_book') }
          assert_includes(session.dump, "##{pid}")
          assert_equal(version, session.version)
          throw(:abort)
        end
      end
      assert_equal(pid, pool.exec('SELECT pg_backend_pid() AS pid').first.fetch('pid'))
    end
  end
end
