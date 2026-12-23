# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'delegate'
require 'pg'
require_relative '../../pgtk'
require_relative 'too_slow'

class Pgtk::Impatient; end

# A transaction session that translates cancellations reported by PostgreSQL
# while it executes a statement. Once a result has been delivered, the caller
# owns any exception raised while consuming it.
class Pgtk::Impatient::Txn < SimpleDelegator
  def initialize(session, timeout)
    super(session)
    @timeout = timeout
  end

  def exec(*args)
    delivered = false
    if block_given?
      __getobj__.exec(*args) do |result|
        delivered = true
        yield(result)
      end
    else
      __getobj__.exec(*args)
    end
  rescue PG::QueryCanceled => e
    raise if delivered || e.result.nil?
    raise(Pgtk::Impatient::TooSlow, "SQL transaction statement was cancelled after a #{@timeout}s timeout was set")
  end
end
