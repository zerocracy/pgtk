# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# Routines and prepared statements can change arbitrary tables and commit
# work before reporting an error. Keep their commands out of the read cache.
module Pgtk::Stash::Procedures
  HIDDEN = %r{
    (?<![[:alnum:]_$[:^ascii:]])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
    (?<![[:alnum:]_$[:^ascii:]])(?<tag>\$(?:[[:alpha:]_[:^ascii:]][[:alnum:]_[:^ascii:]]*)?\$).*?\k<tag> |
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)
  }mx
  private_constant :HIDDEN

  def exec(query, params = [], result = 0, &)
    sql = query.is_a?(Array) ? query.join(' ') : query
    return super unless procedural?(sql)
    if @before_procedure
      @before_procedure.call
      return @pool.exec(sql, params, result, &)
    end
    track do |invoke|
      invoke.call
      @pool.exec(sql, params, result, &)
    end
  end

  def transaction
    track do |invoke|
      super do |session|
        session.before_procedure = invoke
        yield(session)
      end
    end
  end

  attr_writer :before_procedure
  protected :before_procedure=

  private

  def procedural?(sql)
    return false unless /\b(?:CALL|DO|PREPARE|EXECUTE|DEALLOCATE)\b/i.match?(sql)
    /(?:\A|;)\s*(?:CALL|DO|PREPARE|EXECUTE|DEALLOCATE)\b/i.match?(
      sql.gsub(HIDDEN) { |token| token.start_with?('--', '/*') ? ' ' : '?' }
    )
  end

  # Reserve once per transaction, from its first routine until the outer
  # connection finishes committing or rolling back.
  def track
    pending = false
    closed = false
    yield(
      lambda do
        @entrance.with_write_lock do
          raise(IOError, 'The transaction has closed') if closed
          next if pending
          @stash[:routines] = @stash.fetch(:routines, 0) + 1
          pending = true
        end
      end
    )
  ensure
    @entrance.with_write_lock do
      closed = true
      next unless pending
      @stash[:table_mod][:routine] = @stash[:table_mod].fetch(:routine, 0) + 1
      @stash[:queries].clear
      @stash[:tables].clear
      @stash[:routines] -= 1
    end
  end
end
