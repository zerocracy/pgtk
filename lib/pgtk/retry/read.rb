# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'strscan'

# Recognize a single SELECT before repeating a failed database request.
module Pgtk::Retry::Read
  WORD = /[[:alpha:]_][[:alnum:]_$]*/
  DELIMITER = /\$(?:[[:alpha:]_][[:alnum:]_]*)?\$/

  private_constant :WORD, :DELIMITER

  def self.match?(sql)
    scan = StringScanner.new(sql)
    scan.skip(/\s+/)
    return false unless scan.scan(WORD)&.casecmp?('select')
    return true unless /;|\binto\b/i.match?(scan.rest)
    until scan.eos?
      return false unless trivia(scan)
      return trivia(scan) && scan.eos? if scan.scan(';')
      return false unless scan.eos? || expression(scan)
    end
    true
  end

  def self.expression(scan)
    return scan.scan(/'(?:''|\\.|[^'\\])*'/m) if scan.skip(/e(?=')/i)
    word = scan.scan(WORD)
    return !word.casecmp?('into') if word
    return scan.scan(/'(?:''|[^'\\])*'/m) if scan.peek(1) == "'"
    return scan.scan(/"(?:""|[^"])*"/m) if scan.peek(1) == '"'
    tag = scan.scan(DELIMITER)
    tag ? scan.scan_until(Regexp.new(Regexp.escape(tag))) : scan.getch
  end

  def self.trivia(scan)
    loop do
      next if scan.skip(/\s+|--[^\r\n]*/)
      return true unless scan.skip(%r{/\*})
      depth = 1
      until depth.zero?
        return false unless scan.scan_until(%r{/\*|\*/})
        depth += scan.matched == '/*' ? 1 : -1
      end
    end
  end
  private_class_method :expression, :trivia
end
