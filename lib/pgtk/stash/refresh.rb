# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# Read the materialized-view targets of top-level REFRESH commands in a batch.
module Pgtk::Stash::Refresh
  TOKEN = %r{
    (?<![[:alnum:]_$])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | (?:[uU]&)?"(?:""|[^"])*" |
    (?<![[:alnum:]_$])(?<tag>\$(?:[[:alpha:]_][[:alnum:]_]*)?\$).*?\k<tag> |
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)
  }mx
  IDENT = /[[:alpha:]_][[:alnum:]_$]*|\x01\d+\x01(?:\s+uescape\s+\x02\d+\x02)?/i
  TARGET = /\A\s*refresh\s+materialized\s+view\s+(?:concurrently\s+)?(?:(?:#{IDENT})\s*\.\s*){0,2}(#{IDENT})/i
  private_constant :TOKEN, :IDENT, :TARGET

  def self.targets(sql)
    return [] unless /\brefresh\b/i.match?(sql)
    names = []
    masked =
      sql.gsub(TOKEN) do |token|
        if token.start_with?('"') || /\A[uU]&"/.match?(token)
          names << token
          " \x01#{names.size - 1}\x01 "
        elsif token.start_with?("'")
          names << token
          " \x02#{names.size - 1}\x02 "
        else
          token.start_with?('--', '/*') ? ' ' : '?'
        end
      end
    masked.split(';').filter_map do |statement|
      target = TARGET.match(statement)&.[](1)
      next unless target
      target.start_with?("\x01") ? identifier(target, names) : target.downcase
    end
  end

  def self.identifier(target, names)
    index, escape = target.scan(/\d+/).map { |n| Integer(n, 10) }
    raw = names.fetch(index)
    return raw[1...-1].gsub('""', '"') if raw.start_with?('"')
    text = raw[3...-1].gsub('""', '"')
    char = escape ? names.fetch(escape)[1...-1] : '\\'
    esc = Regexp.escape(char)
    pattern = /#{esc}(?:([dD][89aAbB]\h{2})#{esc}([dD][c-fC-F]\h{2})|\+(\h{6})|(\h{4})|(#{esc}))/
    text.gsub(pattern) do |sequence|
      high, low, long, short, doubled = Regexp.last_match.captures
      next char if doubled
      point = high ? 0x10000 + ((high.hex - 0xd800) << 10) + low.hex - 0xdc00 : (long || short).hex
      point <= 0x10ffff && !point.between?(0xd800, 0xdfff) ? point.chr(Encoding::UTF_8) : sequence
    end
  end
  private_class_method :identifier

  def self.commits?(sql)
    return false unless /\b(?:commit|end)\b/i.match?(sql)
    sql.gsub(TOKEN) { |t| t.start_with?('--', '/*') ? ' ' : '?' }.split(';').any? do |statement|
      /\A\s*(?:commit|end)\b/i.match?(statement)
    end
  end
end
