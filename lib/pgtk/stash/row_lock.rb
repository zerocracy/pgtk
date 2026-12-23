# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# Separate row-lock clauses from literal data, comments and actual writes.
module Pgtk::Stash::RowLock
  FOR = /(?<![[:alnum:]_$])for(?![[:alnum:]_$])/i
  CLAUSE = /#{FOR}\s+(?:update|no\s+key\s+update|share|key\s+share)(?![[:alnum:]_$])/i
  QUOTED = /
    (?<![[:alnum:]_$])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
    (?<![[:alnum:]_$])(?<tag>\$(?:[[:alpha:]_][[:alnum:]_]*)?\$).*?\k<tag>
  /mx
  BLOCK = %r{(?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)}
  GAP = /(?:\s+|--[^\r\n]*|#{BLOCK})+/
  TOKENS = /#{QUOTED}|#{GAP}/
  DML = /(?<![[:alnum:]_$])(?:insert\s+into|merge\s+into|delete\s+from|update)(?![[:alnum:]_$])/i
  IDENT = /(?:"(?:[^"]|"")*"|[[:alpha:]_][[:alnum:]_$]*)/
  TARGET = /\G\s+(?:only\s+)?(?:#{IDENT}\s*\.\s*){0,2}(#{IDENT})/i
  private_constant :FOR, :CLAUSE, :QUOTED, :BLOCK, :GAP, :TOKENS, :DML, :IDENT, :TARGET

  # Keep the executable text aligned with the SQL so writes retain their
  # original quoted relation names, including in data-modifying CTEs.
  def self.analyze(sql)
    unless FOR.match?(sql)
      pure = sql.gsub(/\s+/, ' ').strip
      return [pure, pure, nil]
    end
    pure = sql.gsub(TOKENS) do |part|
      next part unless gap?(part)
      /[\r\n]/.match?(part) ? "\n" : ' '
    end.strip
    code = pure.gsub(TOKENS) { |part| gap?(part) ? part : '?' * part.size }
    tables = targets(code, pure) if code.gsub!(CLAUSE) { |clause| ' ' * clause.size }
    [pure, code, tables]
  end

  def self.targets(code, sql)
    code.to_enum(:scan, DML).filter_map do
      name = TARGET.match(sql, Regexp.last_match.end(0))&.[](1)
      next unless name
      name.start_with?('"') ? name[1...-1].gsub('""', '"') : name.downcase
    end
  end

  def self.gap?(part)
    /\A\s/.match?(part) || part.start_with?('--', '/*')
  end
  private_class_method :gap?, :targets
end
