# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'strscan'
require_relative '../pgtk'
require_relative 'impatient'
require_relative 'pool/busy'

# Retry is a decorator for Pool that automatically retries failed SELECT queries.
# It provides fault tolerance for transient database errors by retrying read-only
# operations a configurable number of times before giving up.
#
# This class implements the same interface as Pool but adds retry logic specifically
# for SELECT queries. Non-SELECT queries are executed without retry to maintain
# data integrity and avoid unintended side effects from duplicate writes.
#
# Basic usage:
#
#   # Create and configure a regular pool
#   pool = Pgtk::Pool.new(wire, max: 4)
#   pool.start!
#
#   # Wrap the pool in a retry decorator with 3 attempts
#   retry_pool = Pgtk::Retry.new(pool, attempts: 3)
#
#   # SELECT queries are automatically retried on failure
#   begin
#     retry_pool.exec('SELECT * FROM users WHERE id = $1', [42])
#   rescue PG::Error => e
#     puts "Query failed after 3 attempts: #{e.message}"
#   end
#
#   # Non-SELECT queries are not retried
#   retry_pool.exec('UPDATE users SET active = true WHERE id = $1', [42])
#
#   # Transactions pass through without retry logic
#   retry_pool.transaction do |t|
#     t.exec('SELECT * FROM accounts')  # No retry within transaction
#     t.exec('UPDATE accounts SET balance = balance + 100')
#   end
#
#   # Combining with other decorators
#   impatient = Pgtk::Impatient.new(retry_pool, 5)
#   spy = Pgtk::Spy.new(impatient) do |sql, duration|
#     puts "Query: #{sql} (#{duration}s)"
#   end
#
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2019-2026 Yegor Bugayenko
# License:: MIT
class Pgtk::Retry
  BACKOFFS = [0.05, 0.2, 1.0].freeze
  IDENT_START = /(?:[a-z_]|[^\x00-\x7f])/i
  IDENT_PART = /(?:[a-z0-9_]|[^\x00-\x7f])/i
  DOLLAR_TAG = /\$(?:#{IDENT_START}#{IDENT_PART}*)?\$/
  SQL_TOKEN = /E'(?:\\.|''|[^'\\])*'|'(?:''|[^'])*'|"(?:[^"]|"")*"|#{IDENT_START}(?:#{IDENT_PART}|\$)*/im
  private_constant :DOLLAR_TAG, :SQL_TOKEN, :IDENT_START, :IDENT_PART

  # Constructor.
  #
  # @param [Pgtk::Pool] pool The pool to decorate
  # @param [Integer] attempts Number of attempts to make (default: 3)
  def initialize(pool, attempts: 3)
    raise(ArgumentError, "Attempts must be at least 2, while #{attempts} provided") if attempts < 2
    @pool = pool
    @attempts = attempts
  end

  # Start a new connection pool with the given arguments.
  def start!
    @pool.start!
  end

  # Get the version of PostgreSQL server.
  #
  # @return [String] Version of PostgreSQL server
  def version
    @pool.version
  end

  # Convert internal state into text.
  def dump
    [
      @pool.dump,
      '',
      "Pgtk::Retry (attempts=#{@attempts})"
    ].join("\n")
  end

  # Execute a SQL query with automatic retry on transient failures.
  # Only SELECT queries are retried, since reads are idempotent.
  # Non-SELECT queries propagate the original error immediately, even
  # on PG::ConnectionBad, because that error can be raised after the
  # server already received the query but before the acknowledgement
  # reached the client, and retrying a non-idempotent write could
  # duplicate it. When the underlying error is PG::ConnectionBad, an
  # exponential backoff (see BACKOFFS) is applied between attempts, so
  # that a SELECT failing against an upstream pool that is in its
  # login-failure cache window does not amplify the storm.
  #
  # @param [String] sql The SQL query with params inside (possibly)
  # @return [Array] Result rows
  def exec(sql, *)
    query = sql.is_a?(Array) ? sql.join(' ') : sql
    attempt = 0
    begin
      @pool.exec(sql, *)
    rescue StandardError, Pgtk::Impatient::TooSlow => e
      raise(e) unless query.strip.upcase.start_with?('SELECT')
      raise(e) if !e.is_a?(Pgtk::Pool::Busy) && sequence?(query)
      attempt += 1
      raise(Exhausted, "Retry gave up after #{@attempts} attempts: #{e.message}") if attempt >= @attempts
      sleep(BACKOFFS[attempt - 1] || BACKOFFS.last) if e.is_a?(PG::ConnectionBad)
      retry
    end
  end

  # Run a transaction without retry logic.
  #
  # @yield [Object] Yields the transaction object
  # @return [Object] Result of the block
  def transaction(&)
    @pool.transaction(&)
  end

  private

  # A lost acknowledgement may follow a committed nextval or setval.
  def sequence?(query)
    return false unless /nextval|setval|U&"/i.match?(query)
    scan = StringScanner.new(query)
    function = false
    until scan.eos?
      next if scan.skip(/\s+|--[^\r\n]*/)
      if scan.skip(%r{/\*})
        return true unless comment?(scan)
        next
      end
      return true if function && scan.peek(1) == '('
      return true if scan.match?(/U&"/i)
      if (tag = scan.scan(DOLLAR_TAG))
        return true unless scan.skip_until(Regexp.new(Regexp.escape(tag)))
        function = false
      else
        token = scan.scan(SQL_TOKEN) || scan.getch
        return true if token.start_with?("'") && token.include?('\\')
        function = /\A(?:"(?:setval|nextval)"|setval|nextval)\z/i.match?(token)
      end
    end
    false
  end

  def comment?(scan)
    depth = 1
    until depth.zero?
      return false unless scan.skip_until(%r{/\*|\*/})
      depth += scan.matched == '/*' ? 1 : -1
    end
    true
  end
end

require_relative 'retry/exhausted'
