# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

# Preserve the parameter values used to generate a cached PostgreSQL result.
module Pgtk::Stash::Bindings
  # A refill runs after its caller can reuse the original parameter buffer.
  # Leave opaque values to the caller's type map on the next foreground read.
  def self.snapshot(params)
    catch(:foreground_only) do
      params.map do |param|
        if param.is_a?(Hash)
          param.transform_values { |value| scalar(value) }
        else
          scalar(param)
        end
      end
    end
  end

  def self.scalar(value)
    case value
    when String then value.dup
    when NilClass, Integer, Float, Symbol, TrueClass, FalseClass then value
    else throw(:foreground_only, nil)
    end
  end
  private_class_method :scalar
end
