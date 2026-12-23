# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# A database transaction has its own view of the rows. Its reads and writes
# must reach the same connection until PostgreSQL commits or rolls them back.
class Pgtk::Stash::Txn < Pgtk::Stash
  def exec(query, params = [], result = 0)
    @pool.exec(query, params, result)
  end

  def self.run(pool, stash, loog, entrance)
    pool.transaction { |session| yield(new(session, stash:, loog:, entrance:)) }.tap { expire(stash, entrance) }
  end

  def self.stale(entry, stash)
    generation = stash[:table_mod][:transaction]
    return entry[:stale] if entry[:generation] == generation
    [generation.last, entry[:stale]].compact.max
  end

  # Advance the shared generation after a commit. Its time governs delayed refills.
  def self.expire(stash, entrance)
    entrance.with_write_lock do
      stash[:table_mod][:transaction] = [(stash[:table_mod][:transaction]&.first || 0) + 1, Time.now].freeze
    end
  end
end
