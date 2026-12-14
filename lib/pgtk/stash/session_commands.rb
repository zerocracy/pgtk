# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# Cursor position and notification delivery belong to a PostgreSQL session.
# Keep batches on the normal path so writes still invalidate their tables.
module Pgtk::Stash::SessionCommands
  COMMAND = /(?:DECLARE|FETCH|MOVE|CLOSE|UNLISTEN|LISTEN|NOTIFY)\b/i
  SINGLE = /\A\s*#{COMMAND}[^;]*;?\s*\z/
  HIDDEN = %r{
    (?<![[:alnum:]_$[:^ascii:]])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
    (?<![[:alnum:]_$[:^ascii:]])(?<tag>\$(?:[[:alpha:]_[:^ascii:]][[:alnum:]_[:^ascii:]]*)?\$).*?\k<tag> |
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)
  }mx
  private_constant :COMMAND, :SINGLE, :HIDDEN

  def self.match?(sql)
    return false unless COMMAND.match?(sql)
    SINGLE.match?(sql.gsub(HIDDEN) { |token| token.start_with?('--', '/*') ? ' ' : '?' })
  end
end
