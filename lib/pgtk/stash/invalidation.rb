# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash
  # Expire reads affected by a mutation, including cascades from the current schema.
  module Invalidation
    DDL = /\b(?:ALTER|DROP|CREATE)\b/i
    TABLE_DDL = /(?:\A|;) *(?:ALTER|DROP|CREATE) (?:(?:TEMPORARY|TEMP|UNLOGGED|FOREIGN) )?TABLE\b/i
    HIDDEN = %r{
      (?<![[:alnum:]_$[:^ascii:]])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
      (?<![[:alnum:]_$[:^ascii:]])(?<tag>\$(?:[[:alpha:]_[:^ascii:]][[:alnum:]_[:^ascii:]]*)?\$).*?\k<tag> |
      --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)
    }mx
    private_constant :DDL, :TABLE_DDL, :HIDDEN

    private

    def structure(sql)
      return unless DDL.match?(sql)
      commands = sql.gsub(HIDDEN) { |token| token.start_with?('--', '/*') ? ' ' : '?' }.gsub(/\s+/, ' ').strip
      commands if TABLE_DDL.match?(commands)
    end

    def modify(sql, params, result, schema: nil)
      tables = (schema || sql).scan(ALTS_RE).flatten
      tables.map!(&:downcase)
      tables = related(tables)
      inflight = affected(tables)
      @entrance.with_write_lock do
        inflight.each { |t| @stash[:table_inflight][t] = (@stash[:table_inflight][t] || 0) + 1 }
      end
      changed = nil
      @pool.exec(sql, params, result).tap do
        changed = inflight
        @entrance.with_write_lock { advance } if schema
        changed |= affected(tables)
      end
    ensure
      if inflight
        @entrance.with_write_lock do
          if schema && !changed
            advance
            changed = inflight
          end
          inflight.each { |t| @stash[:table_inflight][t] -= 1 }
          if changed
            invalidate(changed)
            @changes[:tables] |= changed if @changes&.key?(:tables)
          end
        end
      end
    end

    def advance
      @stash[:schema_revision] = (@stash[:schema_revision] || 0) + 1
      @changes[:tables] ||= [] if @changes
    end

    def affected(tables)
      revision = @stash[:schema_revision]
      return tables if tables.empty? || !revision
      snapshot = @cascades
      snapshot = cascade!(revision) unless snapshot && snapshot.first == revision
      tables | related(tables.flat_map { |t| snapshot.last.fetch(t, []) })
    end

    def invalidate(tables)
      now = Time.now
      tables.each do |t|
        old = @stash[:table_mod][t]
        stamp = old && old > now ? old : now
        @stash[:table_mod][t] = stamp
        @stash[:tables][t]&.each do |q|
          @stash[:queries][q]&.each_value { |entry| entry[:stale] = stamp }
        end
      end
    end
  end
end
