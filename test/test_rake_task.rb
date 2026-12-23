# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/liquibase_task'
require_relative '../lib/pgtk/liquicheck_task'
require_relative '../lib/pgtk/pgsql_task'
require_relative 'test__helper'

# Configuration blocks receive the task and the arguments supplied by Rake.
class TestRakeTask < Pgtk::Test
  def test_forwards_optional_rake_arguments
    [Pgtk::PgsqlTask, Pgtk::LiquibaseTask, Pgtk::LiquicheckTask].each do |type|
      passed = nil
      invoke(type) { |config, args = nil| passed = [config, args] }
      assert_instance_of(type, passed.first)
      assert_instance_of(Rake::TaskArguments, passed.last)
      assert_equal('staging', passed.last[:stage])
    end
  end

  def test_passes_both_values_to_a_rest_parameter
    passed = nil
    invoke(Pgtk::LiquicheckTask) { |*args| passed = args }
    assert_equal(2, passed.size)
    assert_instance_of(Pgtk::LiquicheckTask, passed.first)
    assert_equal('staging', passed.last[:stage])
  end

  def test_preserves_single_argument_lambdas
    passed = nil
    assert_same(invoke(Pgtk::LiquicheckTask, &->(config) { passed = config }), passed)
  end

  def test_passes_arguments_to_lambdas
    calls = []
    invoke(Pgtk::LiquicheckTask, &->(task, args = nil) { calls << [task.class, args&.[](:stage)] })
    invoke(Pgtk::LiquicheckTask, &-> { calls << [] })
    invoke(Pgtk::LiquicheckTask, &->(*args) { calls << [args.size, args.last&.[](:stage)] })
    assert_equal([[Pgtk::LiquicheckTask, 'staging'], [], [2, 'staging']], calls)
  end

  private

  def invoke(type, &callback)
    Rake.with_application do
      task = type.new(:configure_db, [:stage], &callback)
      task.stub(:run, nil) { Rake::Task[:configure_db].invoke('staging') }
      return task
    end
  end
end
