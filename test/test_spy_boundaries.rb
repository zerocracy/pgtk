# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/retry'
require_relative '../lib/pgtk/spy'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestSpyBoundaries < Pgtk::Test
  INSERT = "INSERT INTO book (title) VALUES ('boundary')"
  COUNT = 'SELECT count(*) AS n FROM book'

  def test_observes_committed_writes
    fake_pool(2) do |pool|
      events = []
      inner = []
      decorated = Pgtk::Stash.new(Pgtk::Spy.new(pool) { |sql, _| inner << sql })
      spy =
        Pgtk::Spy.new(Pgtk::Retry.new(decorated)) do |sql, elapsed|
          events << [sql, elapsed, pool.exec(COUNT).first.fetch('n')]
        end
      value = Object.new
      def value.tap = :overridden
      spy.transaction do |tx|
        tx.exec(INSERT)
        value
      end.then { |result| assert_same(value, result) }
      assert_equal(['START TRANSACTION', INSERT, 'COMMIT'], events.map(&:first))
      assert_equal(%w[0 0 1], events.map(&:last))
      assert_equal(events.map(&:first), inner)
      assert_operator(events.first[1], :>=, 0)
      assert_operator(events.last[1], :>=, 0)
      minimal = BasicObject.new
      events.clear
      assert_same(minimal, spy.transaction { minimal })
      assert_equal(['START TRANSACTION', 'COMMIT'], events.map(&:first))
    end
  end

  def test_reports_real_rollbacks
    fake_pool do |pool|
      events = []
      spy = Pgtk::Spy.new(pool) { |sql, _| events << sql }
      error = RuntimeError.new('body failed')
      assert_raises(RuntimeError) do
        spy.transaction do |tx|
          tx.exec(INSERT)
          raise(error)
        end
      end.then { |raised| assert_same(error, raised) }
      assert_equal(['START TRANSACTION', INSERT, 'ROLLBACK'], events)
      events.clear
      catch(:leave) do
        spy.transaction do |tx|
          tx.exec(INSERT)
          throw(:leave, :left)
        end
      end.then { |result| assert_equal(:left, result) }
      assert_equal(['START TRANSACTION', INSERT, 'ROLLBACK'], events)
      assert_equal('0', pool.exec(COUNT).first.fetch('n'))
    end
  end

  def test_recognizes_an_aborted_commit
    fake_pool do |pool|
      events = []
      spy = Pgtk::Spy.new(pool) { |sql, _| events << sql }
      spy.transaction do |tx|
        tx.exec(INSERT)
        assert_raises(PG::DivisionByZero) { tx.exec('SELECT 1 / 0') }
      end
      assert_equal(['START TRANSACTION', INSERT, 'SELECT 1 / 0', 'ROLLBACK'], events)
      assert_equal('0', pool.exec(COUNT).first.fetch('n'))
    end
  end

  def test_preserves_deferred_errors
    fake_pool do |pool|
      pool.exec('CREATE TABLE shelf (book_id int REFERENCES book(id) DEFERRABLE INITIALLY DEFERRED)')
      events = []
      spy =
        Pgtk::Spy.new(pool) do |sql, _|
          events << sql
          raise(RuntimeError, 'observer failed during cleanup') if sql == 'ROLLBACK'
        end
      invalid = 'INSERT INTO shelf VALUES (999)'
      second = []
      outer = Pgtk::Spy.new(spy) { |sql, _| second << sql }
      assert_raises(PG::ForeignKeyViolation) { outer.transaction { |tx| tx.exec(invalid) } }.then do |error|
        assert_equal('23503', error.result.error_field(PG::Result::PG_DIAG_SQLSTATE))
      end
      assert_equal(['START TRANSACTION', invalid, 'ROLLBACK'], events)
      assert_equal(events, second)
      assert_equal('0', pool.exec('SELECT count(*) AS n FROM shelf').first.fetch('n'))
    end
  end

  def test_preserves_observer_failures_after_commit
    fake_pool do |pool|
      events = []
      error = PG::QueryCanceled.new('observer stopped')
      spy =
        Pgtk::Spy.new(pool) do |sql, _|
          events << sql
          raise(error) if sql == 'COMMIT'
        end
      second = []
      outer =
        Pgtk::Spy.new(spy) do |sql, _|
          second << sql
          raise(RuntimeError, 'second observer stopped') if sql == 'COMMIT'
        end
      assert_raises(PG::QueryCanceled) { outer.transaction { |tx| tx.exec(INSERT) } }.then do |raised|
        assert_same(error, raised)
      end
      assert_equal(['START TRANSACTION', INSERT, 'COMMIT'], events)
      assert_equal(events, second)
      assert_equal('1', pool.exec(COUNT).first.fetch('n'))
    end
  end

  def test_preserves_delegation_without_events
    events = []
    delegate = Object.new
    delegate.define_singleton_method(:transaction) { |&body| body.call(self) }
    delegate.define_singleton_method(:exec) { |sql| sql }
    legacy = Pgtk::Spy.new(delegate) { |sql, _| events << sql }
    assert_equal('business', legacy.transaction { |tx| tx.exec('business') })
    assert_equal(['business'], events)
    empty = Pgtk::Spy.new(Pgtk::Pool.new(nil, max: 1, timeout: 0.02)) { |sql, _| events << sql }
    assert_raises(Pgtk::Pool::Busy) { empty.transaction { flunk('a busy pool yielded a session') } }
    assert_equal(['business'], events)
  end
end
