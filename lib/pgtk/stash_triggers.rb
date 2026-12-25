# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../pgtk'

class Pgtk::Stash
  private

  # A user trigger can write to a table not named in the triggering SQL.
  # Discover trigger sources with the other dependencies at startup.
  def triggers!
    @stash[:triggers] = @pool.exec(<<~SQL).map { |row| row['relname'] }
      SELECT DISTINCT c.relname
      FROM pg_catalog.pg_trigger t
      JOIN pg_catalog.pg_class c ON t.tgrelid = c.oid
      WHERE NOT t.tgisinternal
    SQL
  end

  # Share a single dependency across reads when trigger targets are unknown.
  def dependencies(query)
    tables = query.scan(READS_RE).flatten
    tables.uniq!
    tables << :trigger unless tables.empty? || @stash[:triggers].to_a.empty?
    tables
  end
end
