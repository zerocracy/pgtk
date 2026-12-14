# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# A function in a PostgreSQL FROM list can read relations that the outer
# query never names. Keep these reads off the table-based cache.
module Pgtk::Stash::TableFunctions
  HIDDEN = %r{
    (?<![[:alnum:]_$[:^ascii:]])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
    (?<![[:alnum:]_$[:^ascii:]])(?<tag>\$(?:[[:alpha:]_[:^ascii:]][[:alnum:]_[:^ascii:]]*)?\$).*?\k<tag> |
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)
  }mx
  IDENT = /[[:alpha:]_[:^ascii:]][[:alnum:]_$[:^ascii:]]*/
  CALL = /(?:LATERAL\s+)?(?!ONLY\b)(?:#{IDENT}\s*\.\s*)*#{IDENT}\s*\(/i
  SOURCE = /\b(?:FROM|JOIN)\s+(?:ROWS\s+FROM\s*\(|#{CALL})/i
  LIST = /\bFROM\b.*?(?=\b(?:WHERE|GROUP|ORDER|HAVING|LIMIT|OFFSET|UNION|FETCH|WINDOW)\b|\z)/im
  NEXT = /,\s*#{CALL}/
  private_constant :HIDDEN, :IDENT, :CALL, :SOURCE, :LIST, :NEXT

  def self.read?(sql)
    return false unless sql.include?('(') && /\bFROM\b/i.match?(sql)
    visible = sql.gsub(HIDDEN) { |token| token.start_with?('"') ? 'quoted' : ' ' }
    return false unless /\A\s*SELECT\b/i.match?(visible)
    return false if /;\s*\S|\bINTO\b/i.match?(visible)
    SOURCE.match?(visible) || visible.scan(LIST).any? { |list| NEXT.match?(list) }
  end
end
