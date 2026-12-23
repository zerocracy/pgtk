# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative 'test__helper'

class TestRollbackLost < Pgtk::Test
  def test_preserves_the_original_error
    fake_pool do |pool|
      cause = RuntimeError.new('work interrupted')
      connection = pool.instance_variable_get(:@pool).map(&:itself).first
      assert_same(
        cause,
        assert_raises(RuntimeError) do
          pool.transaction do |txn|
            txn.exec('SELECT 1')
            connection.close
            raise(cause)
          end
        end
      )
      assert_equal('42', pool.exec('SELECT 42 AS n').first.fetch('n'))
    end
  end

  def test_preserves_a_nonlocal_exit
    fake_pool do |pool|
      connection = pool.instance_variable_get(:@pool).map(&:itself).first
      assert_equal(
        :stopped,
        catch(:abort) do
          pool.transaction do
            connection.close
            throw(:abort, :stopped)
          end
        end
      )
      assert_equal('42', pool.exec('SELECT 42 AS n').first.fetch('n'))
    end
  end
end
