# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'pg'
require_relative 'too_slow'

# Optional deadline for statements that must run outside a transaction.
class Pgtk::Impatient::Fallback
  def initialize(seconds)
    unless seconds.is_a?(Numeric) && seconds.real? && seconds.finite? && !seconds.negative?
      raise(ArgumentError, 'The fallback timeout must be a finite, non-negative number of seconds')
    end
    milliseconds = seconds * 1000
    raise(ArgumentError, 'The fallback timeout exceeds the PostgreSQL limit') if milliseconds > 2_147_483_647
    @ms = seconds.zero? ? 0 : [Integer(milliseconds), 1].max
  end

  def exec(pool, sql, *args)
    pool.session(statement_timeout: @ms) do |bound|
      delivered = false
      if block_given?
        bound.exec(sql, *args) do |result|
          delivered = true
          yield(result)
        end
      else
        bound.exec(sql, *args)
      end
    rescue PG::QueryCanceled => e
      raise if delivered || e.result.nil? || @ms.zero?
      raise(Pgtk::Impatient::TooSlow, "PostgreSQL cancelled the excluded statement with a #{@ms}ms fallback")
    end
  end
end
