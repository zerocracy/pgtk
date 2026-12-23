# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# Invalidate cached relations removed or rebound by a PostgreSQL schema drop.
module Pgtk::Stash::SchemaDrop
  HIDDEN = %r{
    (?<![[:alnum:]_$[:^ascii:]])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
    (?<![[:alnum:]_$[:^ascii:]])(?<tag>\$(?:[[:alpha:]_[:^ascii:]][[:alnum:]_[:^ascii:]]*)?\$).*?\k<tag> |
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)
  }mx
  private_constant :HIDDEN

  def exec(query, params = [], result = 0)
    sql = query.is_a?(Array) ? query.join(' ') : query
    commands = drops(sql)
    return super unless commands
    begin
      return @pool.exec(sql, params, result).tap { dropped! } unless block_given?
      notified = false
      @pool.exec(sql, params, result) do |rows|
        dropped!
        notified = true
        yield(rows)
      end.tap { dropped! unless notified }
    rescue PG::Error => e
      dropped! if e.is_a?(PG::ConnectionBad) || /(?:\A|;)\s*(?:COMMIT|END)\b/i.match?(commands)
      raise
    end
  end

  def transaction
    pending = false
    super do |child|
      observer = Pgtk::Stash::SchemaDrop
      child.singleton_class.prepend(observer) unless child.method(:exec).owner == observer
      child.__send__(:observe) do
        next if pending
        @entrance.with_write_lock { @stash[:pending_drops] = @stash.fetch(:pending_drops, 0) + 1 }
        pending = true
      end
      yield(child)
    end
  ensure
    if pending
      @entrance.with_write_lock do
        expire!
        @stash[:pending_drops] -= 1
      end
    end
  end

  private

  def observe(&block)
    @observer = block
  end

  def dropped!
    @observer ? @observer.call : expire!
  end

  def expire!
    @entrance.with_write_lock do
      @stash[:table_mod][:schema] = @stash[:table_mod].fetch(:schema, 0) + 1
      @stash[:queries].clear
      @stash[:tables].clear
    end
  end

  def drops(sql)
    return unless /\bDROP\b/i.match?(sql)
    visible = sql.gsub(HIDDEN) { |token| token.start_with?('--', '/*') ? ' ' : '?' }
    visible if /(?:\A|;)\s*DROP\s+SCHEMA\b/i.match?(visible)
  end
end
