# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/spy'
require_relative 'test__helper'

class TestTransactionScope < Pgtk::Test
  def test_expires_the_previous_handle
    fake_pool do |pool|
      previous = pool.transaction { |txn| txn }
      pool.transaction do |current|
        current.exec("INSERT INTO book (title) VALUES ('current')")
        error = assert_raises(IOError) { previous.exec('DELETE FROM book') }
        assert_includes(error.message, 'transaction')
        assert_nil(error.cause)
        assert_equal([{ 'title' => 'current' }], current.exec('SELECT title FROM book'))
      end
      assert_equal([{ 'title' => 'current' }], pool.exec('SELECT title FROM book'))
    end
  end

  def test_expires_copies_after_a_nonlocal_exit
    fake_pool do |pool|
      retained =
        catch(:finished) do
          pool.transaction do |txn|
            txn.exec("INSERT INTO book (title) VALUES ('rolled back')")
            throw(:finished, txn.dup.freeze)
          end
        end
      assert_empty(pool.exec('SELECT title FROM book'))
      assert_raises(IOError) { retained.exec('SELECT 1') }
      assert_equal('2', pool.exec('SELECT 2 AS n').first['n'])
    end
  end

  def test_expires_a_decorated_handle_after_rollback
    fake_pool do |pool|
      saved = nil
      assert_raises(RuntimeError) do
        Pgtk::Spy.new(pool).transaction do |txn|
          saved = txn
          assert_equal('3', Thread.new { txn.exec('SELECT $1::int AS n', [3]) }.value.first['n'])
          raise(RuntimeError, 'abort')
        end
      end
      assert_raises(IOError) { saved.exec('SELECT 1') }
    end
  end

  def test_accepts_nested_results
    fake_pool do |pool|
      value =
        pool.transaction do |txn|
          txn.exec('SELECT 4 AS n') do |result|
            Thread.new { txn.exec('SELECT $1::int + 1 AS n', [result.first['n']]).first['n'] }.value
          end
        end
      assert_instance_of(String, value)
      assert_equal('5', value)
    end
  end
end
