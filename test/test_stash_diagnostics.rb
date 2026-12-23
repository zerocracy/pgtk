# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashDiagnostics < Pgtk::Test
  def test_dumps_cache_concurrently
    barrier = Concurrent::CyclicBarrier.new(2)
    pool = Object.new
    pool.define_singleton_method(:dump) do
      raise(RuntimeError, 'The readers did not meet') unless barrier.wait(2)
      'pool'
    end
    stash = Pgtk::Stash.new(pool)
    readers = Array.new(2) { Thread.new { stash.dump } }
    readers.each do |reader|
      refute_nil(reader.join(2), 'Concurrent stash dumps blocked each other')
      assert_includes(reader.value, '0 queries cached')
    end
  ensure
    readers&.each { |reader| reader.kill.join }
  end
end
