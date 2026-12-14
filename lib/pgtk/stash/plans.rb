# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# EXPLAIN must always reach PostgreSQL. With ANALYZE the query runs and
# even a SELECT can call a function that changes an unrelated table.
module Pgtk::Stash::Plans
  PLAN = %r{\A(?:\s++|--[^\r\n]*|(?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/))*EXPLAIN\b}i
  private_constant :PLAN

  def exec(query, params = [], result = 0, &)
    sql = query.is_a?(Array) ? query.join(' ') : query
    return super unless PLAN.match?(sql)
    return @pool.exec(sql, params, result, &) unless /\bANALY[ZS]E\b|;\s*\S/i.match?(sql)
    reserve
    begin
      @pool.exec(sql, params, result, &)
    ensure
      release unless @analysis
    end
  end

  def transaction
    session = nil
    super do |inner|
      session = inner
      session.analysis = { state: :open }
      yield(session)
    end
  ensure
    session&.release
  end

  protected

  attr_writer :analysis

  # A standalone analysis owns a single reservation. A transaction and all
  # copies of its session share one until commit or rollback, even when frozen.
  def release
    @entrance.with_write_lock do
      if @analysis.nil? || @analysis[:state] == :active
        @stash[:table_mod][:routine] = @stash[:table_mod].fetch(:routine, 0) + 1
        @stash[:queries].clear
        @stash[:tables].clear
        @stash[:routines] -= 1
      end
      @analysis[:state] = :closed if @analysis
    end
  end

  private

  def reserve
    @entrance.with_write_lock do
      state = @analysis&.fetch(:state)
      raise(IOError, 'The transaction has closed') if state == :closed
      next if state == :active
      @stash[:routines] = @stash.fetch(:routines, 0) + 1
      @analysis[:state] = :active if @analysis
    end
  end
end
