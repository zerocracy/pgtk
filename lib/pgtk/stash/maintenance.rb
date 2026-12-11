# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'concurrent-ruby'
require_relative '../../pgtk'

class Pgtk::Stash; end

# Report failures from the periodic jobs and from the refill queries those
# jobs dispatch to the worker pool.
class Pgtk::Stash::Maintenance
  def initialize(executor, loog)
    @executor = executor
    @loog = loog
  end

  def every(name, seconds, &)
    Concurrent::TimerTask.execute(execution_interval: seconds, executor: @executor) { report(name, &) }
  end

  def refill(&)
    @executor.post { report(:refill, &) }
  end

  private

  def report(name)
    yield
  rescue StandardError => e
    @loog.warn("Stash #{name} failed: #{e.class}: #{e.message}")
    raise
  end
end
