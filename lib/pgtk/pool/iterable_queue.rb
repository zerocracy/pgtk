# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'
require_relative 'busy'

class Pgtk::Pool; end

# Thread-safe queue implementation that supports iteration.
# Unlike Ruby's Queue class, this implementation allows safe iteration
# over all elements while maintaining thread safety for concurrent access.
#
# This class is used internally by Pool to store database connections
# and provide the ability to iterate over them for inspection purposes.
#
# The queue is bounded by size. When an item is taken out, it remains in
# the internal array but is marked as "taken". When returned, it's placed
# back in its original slot and marked as available.
#
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2019-2026 Yegor Bugayenko
# License:: MIT
class Pgtk::Pool::IterableQueue
  def initialize(size, timeout)
    @size = size
    @timeout = timeout
    @items = []
    @taken = []
    @free = []
    @mutex = Mutex.new
    @condition = ConditionVariable.new
  end

  # Add an item, return a borrowed item, or replace the item originally borrowed.
  def push(item, replaced: item)
    @mutex.synchronize do
      if !item.equal?(replaced) && @items.any? { |current| current.equal?(item) }
        raise(StandardError, 'The replacement already occupies another slot')
      end
      index = @items.index { |current| current.equal?(replaced) }
      if index
        raise(StandardError, 'The item was already returned') unless @taken[index]
      elsif replaced.equal?(item) && @items.size < @size
        index = @items.size
      else
        raise(StandardError, 'The item does not occupy a borrowed slot')
      end
      @items[index] = item
      @taken[index] = false
      @free << index
      @condition.signal
    end
  end

  def pop
    @mutex.synchronize do
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + @timeout
      while @free.empty?
        remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        if remaining <= 0
          raise(Pgtk::Pool::Busy, "No free connection appeared in the pool after #{@timeout}s of waiting")
        end
        @condition.wait(@mutex, remaining)
      end
      index = @free.shift
      @taken[index] = true
      @items[index]
    end
  end

  def size
    @mutex.synchronize do
      @items.size
    end
  end

  def map(&)
    @mutex.synchronize do
      @items.map(&)
    end
  end
end
