# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'rake/tasklib'
require_relative '../pgtk'

# Shared configuration for PgTk's Rake tasks.
class Pgtk::RakeTask < Rake::TaskLib
  private

  def configure(arguments, &callback)
    return unless callback
    values = [self, arguments]
    if callback.lambda?
      kinds = callback.parameters.map(&:first)
      values = values.take(kinds.count(:req) + kinds.count(:opt)) unless kinds.include?(:rest)
    end
    yield(*values)
  end
end
