# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# Bind a stash to an autocommit session while preserving the shared cache,
# lock and foreign-key cascade information.
module Pgtk::Stash::Session
  # A cached result from another session cannot reflect this one's settings.
  module Reads
    private

    def select(pure, params, result)
      @pool.exec(pure, params, result)
    end
  end
  private_constant :Reads

  def session(**settings)
    @pool.session(**settings) do |bound|
      scoped = dup
      scoped.extend(Reads)
      scoped.pool = bound
      yield(scoped)
    end
  end

  protected

  attr_writer :pool
end
