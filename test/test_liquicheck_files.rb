# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/liquicheck_task'
require_relative 'test__helper'

class TestLiquicheckFiles < Pgtk::Test
  def test_skips_xml_directories
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        Dir.mkdir('old.xml')
        File.write('001.xml', '<databaseChangeLog logicalFilePath="001.xml"/>')
        File.write('002.xml', '<databaseChangeLog/>')
        output, = capture_io { assert_raises(SystemExit) { task.invoke } }
        assert_includes(output, '002.xml')
        assert_includes(output, 'logicalFilePath is empty')
        refute_includes(output, 'old.xml')
      end
    end
  end

  def test_closes_changelog_descriptors
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        8.times do |n|
          File.write("#{n}.xml", %(<databaseChangeLog logicalFilePath="#{n}.xml"/>))
        end
        handles = []
        original = File.method(:open)
        acquire =
          lambda do |path, *args, **options, &block|
            assert(handles.all?(&:closed?))
            file = original.call(path, *args, **options)
            handles << file
            next file unless block
            begin
              block.call(file)
            ensure
              file.close
            end
          end
        File.stub(:open, acquire) { task.invoke }
        assert_equal(8, handles.size)
        assert(handles.all?(&:closed?))
      ensure
        handles&.each { |file| file.close unless file.closed? }
      end
    end
  end

  private

  def task
    name = :liquicheck_files
    Rake::Task[name].clear if Rake::Task.task_defined?(name)
    Pgtk::LiquicheckTask.new(name) do |task|
      task.dir = '.'
      task.pattern = '*.xml'
    end
    Rake::Task[name].reenable
    Rake::Task[name]
  end
end
