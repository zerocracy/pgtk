# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'strscan'
require_relative '../../pgtk'

class Pgtk::Stash; end

# Find the relations created by SELECT INTO, including SELECT inside WITH.
module Pgtk::Stash::SelectInto
  WORD = /[[:alpha:]_][[:alnum:]_$]*/
  QUOTED = /"(?:[^"]|"")*"/
  MODIFIERS = %w[temp temporary unlogged table].freeze
  private_constant :WORD, :QUOTED, :MODIFIERS

  def self.targets(sql)
    return unless /\binto\b/i.match?(sql)
    scan = StringScanner.new(sql)
    return unless %w[select with].include?(token(scan)&.downcase)
    destinations = []
    writes = []
    while (word = token(scan))
      target =
        case word.downcase
        when 'into' then destinations
        when 'update' then writes
        when 'delete' then writes if token(scan)&.casecmp?('from')
        end
      target << relation(scan) if target
    end
    (destinations + writes).compact unless destinations.empty?
  end

  def self.relation(scan)
    name = token(scan)
    name = token(scan) while MODIFIERS.include?(name&.downcase) || name&.casecmp?('only') || name == '('
    loop do
      offset = scan.pos
      if token(scan) == '.'
        name = token(scan)
      else
        scan.pos = offset
        break
      end
    end
    name&.start_with?('"') ? name[1...-1].gsub('""', '"') : name&.downcase
  end

  def self.token(scan)
    until scan.eos?
      next if scan.skip(/\s+|--[^\r\n]*/)
      if scan.skip(%r{/\*})
        comment(scan)
        next
      end
      return 'literal' if scan.scan(/[Ee]'(?:''|\\.|[^'\\])*'|'(?:''|[^'])*'/m)
      if (tag = scan.scan(/\$(?:[[:alpha:]_][[:alnum:]_]*)?\$/))
        return unless scan.scan_until(Regexp.new(Regexp.escape(tag)))
        return 'literal'
      end
      return scan.scan(WORD) || scan.scan(QUOTED) || scan.getch
    end
  end

  def self.comment(scan)
    depth = 1
    until depth.zero?
      return scan.terminate unless scan.scan_until(%r{/\*|\*/})
      depth += scan.matched == '/*' ? 1 : -1
    end
  end
  private_class_method :comment, :relation, :token
end
