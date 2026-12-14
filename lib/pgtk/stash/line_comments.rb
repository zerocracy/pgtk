# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# Ignore line comments when finding table names. The SQL sent to PostgreSQL
# retains its original line endings and text, including quoted markers.
module Pgtk::Stash::LineComments
  TOKEN = %r{
    (?<![[:alnum:]_$[:^ascii:]])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
    (?<![[:alnum:]_$[:^ascii:]])(?<tag>\$(?:[[:alpha:]_[:^ascii:]][[:alnum:]_[:^ascii:]]*)?\$).*?\k<tag> |
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)
  }mx
  private_constant :TOKEN

  def self.normalized(sql)
    sql = sql.gsub(TOKEN) { |token| token.start_with?('--') ? ' ' : token } if sql.include?('--')
    sql.gsub(/\s+/, ' ').strip
  end
end
