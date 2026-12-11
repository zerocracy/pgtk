# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'strscan'

# Recognize SELECTs that call PostgreSQL status functions without taking a writer lock.
module Pgtk::Stash::SystemCalls
  FUNCTION = /\A"?pg_[[:alnum:]_]+"?\z/i
  private_constant :FUNCTION

  def self.route(sql)
    return unless /\bpg_[[:alnum:]_]+/i.match?(sql)
    scan = StringScanner.new(sql)
    unless token(scan)&.casecmp?('select')
      return :modify if /(^|\s)pg_[a-z_]+\(/.match?(sql)
      return
    end
    previous = ''
    while (word = token(scan))
      return :read if word == '(' && FUNCTION.match?(previous)
      previous = word
    end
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
      return scan.scan(/"(?:[^"]|"")*"|[[:alpha:]_][[:alnum:]_$]*/) || scan.getch
    end
  end

  def self.comment(scan)
    depth = 1
    until depth.zero?
      return scan.terminate unless scan.scan_until(%r{/\*|\*/})
      depth += scan.matched == '/*' ? 1 : -1
    end
  end
  private_class_method :comment, :token
end
