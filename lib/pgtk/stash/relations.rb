# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

# Recognize configured relation names in the SQL supplied to the stash.
module Pgtk::Stash::Relations
  IDENT = /"(?:[^"]|"")*"|[[:alpha:]_][[:alnum:]_$]*/
  SOURCE = /
    \b(?:FROM|JOIN|TABLE)(?![[:alnum:]_$])\s*
    (?:ONLY(?![[:alnum:]_$])\s*)?(?:\(\s*)*
    (?:(?:#{IDENT})\s*\.\s*)*(#{IDENT})
  /ix

  private_constant :IDENT, :SOURCE

  def self.touch?(sql, names)
    return false if names.empty?
    return true if /\bU&"/i.match?(sql)
    if %r{/\*|--|\\|\$[[:alnum:]_]*\$}.match?(sql)
      return names.any? { |name| sql.downcase.include?(name.downcase.gsub('"', '""')) }
    end
    plain = sql.gsub(/"(?:[^"]|"")*"|'(?:''|[^'])*'/) { |token| token.start_with?("'") ? ' ' : token }
    return true if plain.scan(SOURCE).flatten.any? { |id| names.include?(identifier(id)) }
    sources = plain.split(/\bFROM\b/i, 2)[1]
    return false unless sources&.include?(',')
    sources.scan(IDENT).any? { |id| names.include?(identifier(id)) }
  end

  def self.identifier(id)
    id.start_with?('"') ? id[1...-1].gsub('""', '"') : id.downcase
  end
  private_class_method :identifier
end
