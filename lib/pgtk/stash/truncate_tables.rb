# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'strscan'
require_relative '../../pgtk'

class Pgtk::Stash; end

# Names of the explicit relation targets in PostgreSQL TRUNCATE.
module Pgtk::Stash::TruncateTables
  IDENT = /"(?:[^"]|"")+"|[[:alpha:]_][[:alnum:]_$]*/
  private_constant :IDENT

  def self.names(sql)
    return unless /\bTRUNCATE\b/i.match?(sql)
    scan = StringScanner.new(sql)
    targets = nil
    loop do
      space(scan)
      if scan.skip(/TRUNCATE\b/i)
        targets ||= []
        list(scan, targets)
      end
      break unless separator?(scan)
    end
    targets
  end

  def self.list(scan, targets)
    space(scan)
    scan.skip(/TABLE\b/i)
    loop do
      space(scan)
      bracket = scan.skip(/ONLY\b/i) && space(scan) && scan.skip(/\(/)
      space(scan) if bracket
      name = relation(scan)
      break unless name
      targets << name
      scan.skip(/\)/) if bracket
      scan.skip(/\*/)
      space(scan)
      break unless scan.skip(/,/)
    end
  end

  # Locate a statement terminator outside PostgreSQL literals and comments.
  def self.separator?(scan)
    while scan.scan_until(%r{;|--|/\*|\b[eE]'|'|"|\$(?:[[:alpha:]_][[:alnum:]_]*)?\$})
      token = scan.matched
      case token
      when ';' then return true
      when '--', '/*'
        scan.pos -= token.bytesize
        space(scan)
      when "'" then scan.skip(/(?:''|[^'])*'/m)
      when '"' then scan.skip(/(?:""|[^"])*"/m)
      when "E'", "e'" then scan.skip(/(?:''|\\.|[^'\\])*'/m)
      else
        return false unless scan.scan_until(Regexp.new(Regexp.escape(token)))
      end
    end
    false
  end

  def self.relation(scan)
    loop do
      name = scan.scan(IDENT)
      return unless name
      space(scan)
      next if scan.skip(/\./) && space(scan)
      return name.start_with?('"') ? name[1...-1].gsub('""', '"') : name.downcase
    end
  end

  def self.space(scan)
    loop do
      scan.skip(/\s+/)
      next if scan.skip(/--[^\r\n]*/)
      return true unless scan.skip(%r{/\*})
      depth = 1
      until depth.zero?
        return false unless scan.scan_until(%r{/\*|\*/})
        depth += scan.matched == '/*' ? 1 : -1
      end
    end
  end

  private_class_method :list, :relation, :separator?, :space
end
