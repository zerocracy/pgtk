# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/liquicheck_task'
require_relative 'test__helper'

class TestLiquicheckContexts < Pgtk::Test
  def test_checks_inherited_contexts
    assert_includes(check('context="production"', '', '001', failure: true), 'has no suffix in production context')
    assert_empty(check('context="production"', '', '001-production'))
    assert_empty(check('', '', '001'))
  end

  def test_checks_context_filters
    output = check('', 'contextFilter="test"', '001', failure: true)
    assert_includes(output, 'has no suffix in test context')
    output = check('contextFilter="qa"', 'context="smoke"', '001', failure: true)
    assert_includes(output, 'has no suffix in (qa) AND (smoke) context')
    assert_includes(check('context="qa OR prod"', 'context="smoke"', '001', failure: true), '(qa OR prod) AND (smoke)')
    assert_empty(check('context="qa"', 'context="smoke"', '001-qa'))
  end

  private

  def check(root, local, id, failure: false)
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        File.write('001.xml', <<~XML)
          <databaseChangeLog logicalFilePath="001.xml" #{root}>
            <changeSet id="#{id}" author="bob" #{local}><sql>SELECT 1</sql></changeSet>
          </databaseChangeLog>
        XML
        name = :check_context
        Rake::Task[name].clear if Rake::Task.task_defined?(name)
        Pgtk::LiquicheckTask.new(name) do |t|
          t.dir = '.'
          t.pattern = '*.xml'
        end
        Rake::Task[name].reenable
        capture_io do
          if failure
            assert_equal(1, assert_raises(SystemExit) { Rake::Task[name].invoke }.status)
          else
            Rake::Task[name].invoke
          end
        end.first
      end
    end
  end
end
