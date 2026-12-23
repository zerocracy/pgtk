# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash
  private

  def modify(pure, params, result, views = nil)
    tables = related(views || pure.scan(ALTS_RE).flatten)
    affected = tables | related(tables.flat_map { |t| @cascades&.fetch(t, []) || [] })
    @entrance.with_write_lock do
      affected.each { |t| @stash[:table_inflight][t] = (@stash[:table_inflight][t] || 0) + 1 }
    end
    delivered = false
    changed = false
    begin
      value =
        if block_given?
          @pool.exec(pure, params, result) do |rows|
            @entrance.with_write_lock { record(affected, views, pure) }
            delivered = true
            yield(rows)
          end
        else
          @pool.exec(pure, params, result)
        end
      changed = true
    rescue StandardError => e
      changed = views && (!(e.is_a?(PG::ServerError) && e.result) || Refresh.commits?(pure))
      raise
    ensure
      @entrance.with_write_lock do
        affected.each { |t| @stash[:table_inflight][t] -= 1 }
        record(affected, views, pure) if changed && !delivered
      end
    end
    value
  end

  def record(tables, views, sql)
    if @refreshed && views
      @refreshed.concat(tables).uniq!
      return unless Refresh.commits?(sql)
    end
    invalidate(tables)
  end

  def invalidate(tables)
    now = Time.now
    tables.each do |t|
      old = @stash[:table_mod][t]
      stamp = old && old > now ? old : now
      @stash[:table_mod][t] = stamp
      @stash[:tables][t]&.each do |q|
        @stash[:queries][q]&.each_value { |entry| entry[:stale] = stamp }
      end
    end
  end
end
