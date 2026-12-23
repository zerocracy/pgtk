# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashTransaction < Pgtk::Test
  COUNT = 'SELECT count(*) FROM book'
  INSERT = "INSERT INTO book (title) VALUES ('transaction')"

  def test_isolates_rolled_back_rows
    fake_pool(2) do |pool|
      stash = Pgtk::Stash.new(pool)
      assert_raises(RuntimeError) do
        stash.transaction do |tx|
          tx.exec(INSERT)
          assert_equal('1', tx.exec(COUNT).first.fetch('count'))
          assert_equal('0', stash.exec(COUNT).first.fetch('count'))
          raise(RuntimeError, 'roll back')
        end
      end
      assert_equal('0', stash.exec(COUNT).first.fetch('count'))
    end
  end

  def test_reads_committed_rows
    fake_pool(2) do |pool|
      stash = Pgtk::Stash.new(pool)
      stash.transaction do |tx|
        tx.exec(INSERT)
        assert_equal('0', stash.exec(COUNT).first.fetch('count'))
        tx.exec(COUNT).first.fetch('count')
      end.then { |count| assert_equal('1', count) }
      assert_equal('1', stash.exec(COUNT).first.fetch('count'))
      assert_same(stash.exec(COUNT), stash.exec(COUNT))
    end
  end

  def test_refreshes_overlapping_reads
    fake_pool(2) do |pool|
      stash = Pgtk::Stash.new(pool)
      writer =
        Fiber.new do
          stash.transaction do |tx|
            tx.exec(INSERT)
            Fiber.yield
          end
        end
      writer.resume
      read = pool.method(:exec)
      pool.stub(:exec, ->(*args) { read.call(*args).tap { writer.resume } }) do
        assert_equal('0', stash.exec(COUNT).first.fetch('count'))
      end
      assert_equal('1', stash.exec(COUNT).first.fetch('count'))
    end
  end

  def test_keeps_a_hit_during_commit
    fake_pool(2) do |pool|
      stash = Pgtk::Stash.new(pool)
      expected = stash.exec(COUNT)
      writer = Fiber.new { stash.transaction { |tx| tx.exec(INSERT) } }
      bump = stash.method(:bump)
      crossing =
        lambda do |*args|
          writer.resume if writer.alive?
          bump.call(*args)
        end
      stash.stub(:bump, crossing) do
        assert_same(expected, stash.exec(COUNT))
      end
      assert_equal('1', stash.exec(COUNT).first.fetch('count'))
    end
  end

  def test_keeps_usage_on_the_serving_generation
    fake_pool(2) do |pool|
      stash = Pgtk::Stash.new(pool)
      expected = stash.exec(COUNT)
      writer =
        Fiber.new do
          stash.transaction { |tx| tx.exec(INSERT) }
          stash.exec(COUNT)
        end
      bump = stash.method(:bump)
      lookup = true
      crossing =
        lambda do |*args|
          if lookup
            lookup = false
            writer.resume
          end
          bump.call(*args)
        end
      stash.stub(:bump, crossing) do
        assert_same(expected, stash.exec(COUNT))
      end
      assert_equal(1, stash.instance_variable_get(:@stash).fetch(:queries).fetch(COUNT).values.first.fetch(:popularity))
    end
  end

  def test_refills_the_current_generation
    fake_pool(2) do |pool|
      stash = Pgtk::Stash.new(pool, refill: nil, retirement: nil, capping: nil, delay: 0)
      stash.start!
      stash.exec(COUNT)
      stash.transaction { |tx| tx.exec(INSERT) }
      executor = stash.instance_variable_get(:@tpool)
      executor.stub(:post, ->(&work) { work.call }) do
        fetch = pool.method(:exec)
        pool.stub(:exec, ->(*args) { fetch.call(*args).tap { stash.transaction { |tx| tx.exec(INSERT) } } }) do
          stash.__send__(:replenish, COUNT)
        end
        assert_includes(stash.__send__(:ranked), COUNT)
        stash.__send__(:replenish, COUNT)
        refute_includes(stash.__send__(:ranked), COUNT)
        pool.stub(:exec, ->(*) { flunk('the completed refill must warm this generation') }) do
          assert_equal('2', stash.exec(COUNT).first.fetch('count'))
        end
      end
    end
  end
end
