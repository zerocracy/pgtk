# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# Explicit PostgreSQL configuration commands and functions depend on the session.
module Pgtk::Stash::SessionSettings
  FUNCTION = %r{(?<![\w$])(?:current_setting|set_config)"?\s*(?:\(|/\*|--)}i
  COMMAND = /\A\s*(?:show|reset|set)\b/i
  TOKEN = %r{'(?:''|[^'])*'|"(?:""|[^"])*"|--[^\n]*|/\*.*?\*/}m
  private_constant :FUNCTION, :COMMAND, :TOKEN

  def self.match?(sql)
    return true if COMMAND.match?(sql)
    return false unless FUNCTION.match?(sql) || %r{\A\s*(?:--|/\*)}.match?(sql) || /\bU&"/i.match?(sql)
    return true if /\bU&"|\\|\$(?:\$|[a-z_]|[^[:ascii:]])/i.match?(sql) || sql.scan('/*').size > 1
    code =
      sql.gsub(TOKEN) do |token|
        token.match?(/\A"(?:current_setting|set_config)"\z/i) ? token[1...-1] : ' '
      end
    COMMAND.match?(code) || FUNCTION.match?(code)
  end
end
