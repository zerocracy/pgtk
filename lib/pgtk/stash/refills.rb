# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'concurrent-ruby'
require_relative '../../pgtk'

class Pgtk::Stash; end

# Prevent consecutive timer ticks from queuing multiple reads for the
# same query and parameter key while its previous refill is pending.
class Pgtk::Stash::Refills
  def initialize
    @jobs = Concurrent::Map.new
  end

  def post(executor, key)
    token = Object.new
    return if @jobs.put_if_absent(key, token)
    begin
      accepted =
        executor.post do
          yield
        ensure
          @jobs.delete_pair(key, token)
        end
    ensure
      @jobs.delete_pair(key, token) unless accepted
    end
  end
end
