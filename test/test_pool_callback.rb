# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/wire/yaml'
require_relative 'test__helper'

class TestPoolCallback < Pgtk::Test
  def test_keeps_the_session_after_a_callback_error
    fake_pool do |pool|
      pool.exec('CREATE TEMPORARY TABLE receipt AS SELECT 19 AS id')
      assert_raises(ArgumentError) do
        pool.exec('SELECT id FROM receipt') do |rows|
          assert_equal('19', rows[0]['id'])
          raise(ArgumentError, 'cannot process receipt')
        end
      end
      assert_equal('19', pool.exec('SELECT id FROM receipt')[0]['id'])
    end
  end

  def test_keeps_the_session_after_a_rollback
    fake_pool do |pool|
      pool.exec('CREATE TEMPORARY TABLE receipt AS SELECT 19 AS id')
      assert_raises(ArgumentError) do
        pool.transaction do |txn|
          txn.exec('INSERT INTO receipt VALUES (20)')
          raise(ArgumentError, 'cannot finish receipt')
        end
      end
      assert_equal([{ 'id' => '19' }], pool.exec('SELECT id FROM receipt'))
    end
  end
end
