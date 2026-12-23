# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

# Detach PostgreSQL row containers and decoded values from a cached result.
module Pgtk::Stash::Rows
  def self.copy(value, seen = {}.compare_by_identity)
    return seen[value] if seen.key?(value)
    duplicate = value.dup
    seen[value] = duplicate
    case value
    when Array
      duplicate.map! { |item| copy(item, seen) }
    when Hash
      duplicate.clear
      value.each { |key, item| duplicate[copy(key, seen)] = copy(item, seen) }
    when Struct
      value.each_pair { |name, item| duplicate[name] = copy(item, seen) }
    end
    duplicate
  end
end
