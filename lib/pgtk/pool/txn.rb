# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'tago'
require_relative '../../pgtk'

class Pgtk::Pool; end

# A temporary class to execute a single SQL request.
#
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2019-2026 Yegor Bugayenko
# License:: MIT
class Pgtk::Pool::Txn
  def initialize(conn, log)
    @conn = conn
    @log = log
  end

  # Subscribe to the boundaries of the transaction that yielded this session.
  # PostgreSQL completed the initial command before the session was yielded.
  def boundaries(&observer)
    return unless @opened
    (@observers ||= []) << observer
    yield(*@opened)
  end

  # Send a boundary command and publish the outcome confirmed by PostgreSQL.
  def boundary(sql)
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    command =
      begin
        exec(sql, &:cmd_status)
      rescue PG::ServerError => e
        if sql == 'COMMIT' && e.result && @conn.transaction_status == PG::Constants::PQTRANS_IDLE
          begin
            notify('ROLLBACK', start)
          rescue StandardError => failure
            @log.warn("Observer failed after rejected COMMIT: #{failure.message}")
          end
        end
        raise
      end
    notify(command == 'BEGIN' ? sql : command, start)
    command
  end

  # Exec a single parameterized command.
  # @param [String] query The SQL query with params inside (possibly)
  # @param [Array] args List of arguments
  # @param [Integer] result Should be 0 for text results, 1 for binary
  # @yield [Hash] Rows
  def exec(query, args = [], result = 0)
    start = Time.now
    sql = query.is_a?(Array) ? query.join(' ') : query
    @conn.instance_variable_set(:@pgtk_last_query, sql)
    @conn.instance_variable_set(:@pgtk_started_at, start)
    begin
      out =
        if args.empty?
          @conn.exec(sql) do |res|
            if block_given?
              yield(res)
            else
              res.each.to_a
            end
          end
        else
          @conn.exec_params(sql, args, result) do |res|
            if block_given?
              yield(res)
            else
              res.each.to_a
            end
          end
        end
    rescue StandardError => e
      @log.error("#{sql} -> #{e.message}")
      raise(e)
    end
    if (Time.now - start) < 1
      @log.debug("#{sql} >> #{start.ago} / #{@conn.object_id}")
    else
      @log.info("#{sql} >> #{start.ago}")
    end
    out
  end

  private

  def notify(sql, start)
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    @opened = sql == 'START TRANSACTION' ? [sql, elapsed] : nil
    observers = @observers
    @observers = nil unless @opened
    first = nil
    observers&.each do |observer|
      observer.call(sql, elapsed)
    rescue StandardError => e
      first ||= e
    end
    raise(first) if first
  end
end
