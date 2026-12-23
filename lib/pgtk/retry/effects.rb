# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../pool/busy'

# Replaying a notification or a session lock can repeat a committed effect.
module Pgtk::Retry::Effects
  NAME = /pg_notify|pg_(?:try_)?advisory_lock(?:_shared)?|pg_advisory_unlock(?:_shared|_all)?/i
  FUNCTION = /\A(?:#{NAME}|"#{NAME}")\z/
  TOKEN = %r{
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/) |
    (?<tag>\$(?:[[:alpha:]_[:^ascii:]][[:alnum:]_[:^ascii:]]*)?\$).*?\k<tag> |
    [uU]&"(?:""|[^"])*" | [eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
    [[:alpha:]_[:^ascii:]][[:alnum:]_$[:^ascii:]]* | \S
  }mx
  private_constant :NAME, :FUNCTION, :TOKEN

  def self.called?(query)
    return false unless NAME.match?(query) || /U&"/i.match?(query)
    state = nil
    query.scan(TOKEN) do
      token = Regexp.last_match(0)
      next if token.start_with?('--', '/*')
      return true if token == '(' && %i[function encoded].include?(state)
      return true if token.start_with?("'") && token.include?('\\')
      state = advance(state, token)
    end
    false
  end

  def self.advance(state, token)
    return :alias if token.casecmp?('AS') || token == ')'
    return if state == :alias
    return :escape if state == :encoded && token.casecmp?('UESCAPE')
    return :function if state == :escape || FUNCTION.match?(token)
    :encoded if /\A[uU]&"/.match?(token)
  end
  private_class_method :advance
end
