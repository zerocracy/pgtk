# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/retry'
require_relative 'test__helper'

class TestRetryRead < Pgtk::Test
  def test_retries_quoted_separators
    fake_pool do |pool|
      sql = ['SeLeCt /* first /* nested */ last */', '$$; INTO$$ AS "a;b"; -- end']
      attempts = 0
      execute = pool.method(:exec)
      flaky =
        lambda do |query|
          attempts += 1
          raise(PG::ConnectionBad, 'transient read failure') if attempts == 1
          execute.call(query)
        end
      pool.stub(:exec, flaky) do
        assert_equal([{ 'a;b' => '; INTO' }], Pgtk::Retry.new(pool).exec(sql))
      end
      assert_equal(2, attempts)
    end
  end

  def test_preserves_a_lost_reply_after_a_batch_write
    fake_pool do |pool|
      query = "SELECT ';' AS marker; INSERT INTO book (title) VALUES ('batch')"
      error = PG::ConnectionBad.new('reply lost after dispatch')
      pool.stub(:exec, disconnected(pool.method(:exec), error)) do
        assert_same(error, assert_raises(PG::ConnectionBad) { Pgtk::Retry.new(pool).exec(query) })
      end
      assert_equal('1', pool.exec("SELECT count(*) FROM book WHERE title = 'batch'").first.fetch('count'))
    end
  end

  def test_preserves_a_lost_reply_after_select_into
    fake_pool do |pool|
      error = PG::ConnectionBad.new('reply lost after creating the table')
      pool.stub(:exec, disconnected(pool.method(:exec), error)) do
        assert_same(
          error, assert_raises(PG::ConnectionBad) { Pgtk::Retry.new(pool).exec('SELECT 42 AS id INTO TEMP snapshot') }
        )
      end
      assert_equal([{ 'id' => '42' }], pool.exec('TABLE snapshot'))
    end
  end

  private

  def disconnected(execute, error)
    lambda do |sql|
      execute.call(sql)
      raise(error)
    end
  end
end
