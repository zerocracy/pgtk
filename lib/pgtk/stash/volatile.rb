# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# PostgreSQL clock and random expressions that can change without a table write.
module Pgtk::Stash::Volatile
  CLOCK = /current_timestamp|current_date|current_time|localtimestamp|localtime/i
  FUNCTION = /
    clock_timestamp|statement_timestamp|transaction_timestamp|timeofday|
    random(?:_normal)?|gen_random_uuid|uuidv[47]
  /ix
  FUNCTION_NAME = /\A#{FUNCTION}\z/
  EXPRESSION = %r{(?<![\w$])(?:#{CLOCK}(?![\w$])|#{FUNCTION}"?\s*(?:\(|/\*|--))}
  QUOTED = /'(?:''|[^'])*'|"(?:""|[^"])*"/

  private_constant :CLOCK, :FUNCTION, :FUNCTION_NAME, :EXPRESSION, :QUOTED

  def self.match?(sql)
    return true if /\bU&"/i.match?(sql)
    return false unless EXPRESSION.match?(sql)
    return true if %r{--|/\*|\\|\$\w*\$}.match?(sql)
    EXPRESSION.match?(
      sql.gsub(QUOTED) do |token|
        name = token[1...-1]
        token.start_with?('"') && FUNCTION_NAME.match?(name) ? name : ' '
      end
    )
  end
end
