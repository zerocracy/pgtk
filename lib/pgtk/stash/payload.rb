# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

# Size of the variable-length data retained in cached PostgreSQL results.
module Pgtk::Stash::Payload
  def self.bytes(pending)
    seen = {}.compare_by_identity
    bytes = 0
    until pending.empty?
      value = pending.pop
      next if seen.key?(value)
      seen[value] = true
      case value
      when String then bytes += value.bytesize
      when Array then pending.concat(value)
      when Hash then value.each_value { |v| pending << v }
      end
    end
    bytes
  end
end
