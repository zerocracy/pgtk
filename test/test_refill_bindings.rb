# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestRefillBindings < Pgtk::Test
  def test_refills_the_original_parameter_values
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool, refill: nil, capping: nil, retirement: nil)
      stash.start!
      pool.exec("INSERT INTO book (title) VALUES ('original'), ('other')")
      query = 'SELECT title FROM book WHERE title = $1'
      str = +'original'
      params = [str]
      assert_equal([{ 'title' => 'original' }], stash.exec(query, params))
      str.replace('other')
      params.replace(['other'])
      stash.exec('UPDATE book SET title = title')
      refill(stash, query)
      assert_equal([{ 'title' => 'original' }], stash.exec(query, ['original']))
      assert_equal(['other'], params)
    end
  end

  def test_refills_typed_binary_params
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool, refill: nil, capping: nil, retirement: nil)
      stash.start!
      pool.exec("INSERT INTO book (title) VALUES ('row')")
      query = "SELECT encode($1::bytea, 'hex') AS bytes FROM book"
      typed = { value: +"a\x00b".b, type: 17, format: 1 }
      assert_equal('610062', stash.exec(query, [typed]).first.fetch('bytes'))
      typed[:value].replace('other')
      typed[:format] = 0
      stash.exec('UPDATE book SET title = title')
      refill(stash, query)
      assert_equal('610062', stash.exec(query, [{ value: "a\x00b".b, type: 17, format: 1 }]).first.fetch('bytes'))
    end
  end

  private

  def refill(stash, query)
    stash.__send__(:replenish, query)
    workers = stash.instance_variable_get(:@tpool)
    workers.shutdown
    assert(workers.wait_for_termination(10))
  end
end
