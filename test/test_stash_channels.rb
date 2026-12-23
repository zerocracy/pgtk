# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashChannels < Pgtk::Test
  def test_preserves_the_name_of_a_subscription
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT pg_listening_channels() AS name'
      stash.exec(['/* subscribe */ LiStEn', '"book  changes"'])
      assert_equal([{ 'name' => 'book  changes' }], pool.exec(query))
      stash.exec('UNLISTEN "book  changes"')
      assert_empty(pool.exec(query))
      stash.exec('LISTEN news')
      stash.exec('UNLISTEN *')
      assert_empty(pool.exec(query))
    end
  end

  def test_delivers_each_notification_once
    listening do |stash, listener|
      query = 'SELECT title FROM book'
      before = stash.exec(query)
      assert_empty(before)
      2.times { stash.exec("NOTIFY changes, 'new  title; UPDATE book'; -- delivered") }
      2.times { assert_equal('new  title; UPDATE book', receive(listener)) }
      assert_nil(listener.wait_for_notify(0.1))
      assert_same(before, stash.exec(query))
      quoted = "SELECT 'NOTIFY changes' AS example FROM book"
      assert_same(stash.exec(quoted), stash.exec(quoted))
    end
  end

  def test_observes_the_transaction_boundary
    listening do |stash, listener|
      stash.transaction do |session|
        session.exec("NOTIFY changes, 'commit'")
        assert_nil(listener.wait_for_notify(0.1))
      end
      assert_equal('commit', receive(listener))
      catch(:cancel) do
        stash.transaction do |session|
          session.exec("NOTIFY changes, 'discard'")
          throw(:cancel)
        end
      end
      assert_nil(listener.wait_for_notify(0.1))
    end
  end

  def test_expires_a_write_after_a_notification
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT title FROM book'
      assert_empty(stash.exec(query))
      stash.exec("NOTIFY changes; INSERT INTO book (title) VALUES ('A')")
      assert_equal([{ 'title' => 'A' }], stash.exec(query))
    end
  end

  private

  def listening
    fake_config do |file|
      wire = Pgtk::Wire::Yaml.new(file)
      pool = Pgtk::Pool.new(wire, max: 1)
      pool.start!
      listener = wire.connection
      listener.exec('LISTEN changes')
      yield(Pgtk::Stash.new(pool), listener)
    ensure
      listener&.close
    end
  end

  def receive(listener)
    message = nil
    listener.wait_for_notify(1) { |_, _, payload| message = payload }
    message
  end
end
