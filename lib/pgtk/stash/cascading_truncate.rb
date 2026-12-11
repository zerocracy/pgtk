# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'pg'
require_relative '../../pgtk'

class Pgtk::Stash; end

# Recognize PostgreSQL TRUNCATE statements whose final option is CASCADE.
module Pgtk::Stash::CascadingTruncate
  HIDDEN = %r{
    (?<![[:alnum:]_$])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' |
    [uU]&"(?:""|[^"])*"(?:\s*(?i:uescape)\s*'(?:''|[^'])*')? | "(?:""|[^"])*" |
    (?<![[:alnum:]_$])(?<tag>\$(?:[[:alpha:]_][[:alnum:]_]*)?\$).*?\k<tag> |
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)
  }mx
  WORD = /[[:alpha:]_][[:alnum:]_$]*/
  NAME = /(?:#{WORD}\s*\.\s*){0,2}#{WORD}/
  TARGET = /(?>only(?![[:alnum:]_$])\s*(?:\(\s*#{NAME}\s*\)|#{NAME})|#{NAME})(?:\s*\*)?/i
  SPACE = /(?:\s+|(?<=[*)]))/
  OPTIONS = /(?:#{SPACE}(?:restart|continue)\s+identity)?#{SPACE}cascade\s*\z/i
  COMMAND = /\A\s*truncate\s+(?:table\s+|(?!table\b))#{TARGET}(?:\s*,\s*#{TARGET})*#{OPTIONS}/i
  private_constant :HIDDEN, :WORD, :NAME, :TARGET, :SPACE, :OPTIONS, :COMMAND

  def cascading?(sql)
    return false unless /\btruncate\b/i.match?(sql) && /\bcascade\b/i.match?(sql)
    statements(sql).any? { |statement| COMMAND.match?(statement) }
  end

  def commits?(sql)
    return false unless /\b(?:commit|end)\b/i.match?(sql)
    statements(sql).any? { |statement| /\A\s*(?:commit|end)\b/i.match?(statement) }
  end

  def statements(sql)
    sql.gsub(HIDDEN) do |token|
      if token.start_with?('--', '/*')
        ' '
      elsif token.start_with?('"') || /\A[uU]&"/.match?(token)
        ' identifier '
      else
        '?'
      end
    end.split(';')
  end
  private :cascading?, :commits?, :statements

  # Execute a database transaction.
  #
  # @yield [Pgtk::Stash] A stash connected to the transaction
  # @return [Object] The result of the block
  def transaction
    scope = nil
    completed = false
    value =
      @pool.transaction do |t|
        scope = Pgtk::Stash.new(t, stash: @stash, loog: @loog, entrance: @entrance)
        scope.truncated = false
        begin
          result = yield(scope)
          completed = true
        ensure
          scope.truncated = false unless completed
        end
        result
      end
    return value unless scope&.truncated
    expire
    value
  rescue StandardError => e
    expire if completed && scope&.truncated && !(e.is_a?(PG::ServerError) && e.result)
    raise
  end

  attr_accessor :truncated
  protected :truncated, :truncated=

  private

  def truncating?(sql)
    cascading?(sql) || (@truncated && commits?(sql))
  end

  def truncate(sql, params, result)
    delivered = false
    explicit = commits?(sql)
    value =
      if block_given?
        @pool.exec(sql, params, result) do |rows|
          delivered = true
          expire(explicit:)
          yield(rows)
        end
      else
        @pool.exec(sql, params, result)
      end
    return value if delivered
    expire(explicit:)
    value
  rescue StandardError => e
    expire(explicit:) unless delivered || (!explicit && e.is_a?(PG::ServerError) && e.result)
    raise
  end

  def expire(explicit: false)
    unless @truncated.nil?
      @truncated = true
      return unless explicit
    end
    @entrance.with_write_lock do
      @stash[:table_mod][:truncation] = (@stash[:table_mod][:truncation] || 0) + 1
      stamp = Time.now
      @stash[:queries].each_value do |entries|
        entries.each_value do |entry|
          entry[:stale] = stamp
          entry[:truncated] = true
        end
      end
    end
  end
end
