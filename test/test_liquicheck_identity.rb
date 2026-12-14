# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/liquicheck_task'
require_relative 'test__helper'

class TestLiquicheckIdentity < Pgtk::Test
  def test_reports_both_files_for_a_shared_identity
    Dir.mktmpdir do |dir|
      write(dir, 'a')
      write(dir, 'b')
      out, = capture_io { assert_equal(1, assert_raises(SystemExit) { check(dir) }.status) }
      assert_includes(out, '002-rollout.xml::002::team')
      assert_includes(out, 'a/002-rollout.xml')
      assert_includes(out, 'b/002-rollout.xml')
    end
  end

  def test_distinguishes_path_author_and_id
    Dir.mktmpdir do |dir|
      write(dir, 'a')
      write(dir, 'b', name: '002-another.xml')
      write(dir, 'c', author: 'other')
      write(dir, 'd', id: '002-other')
      assert_silent { check(dir) }
    end
  end

  def test_limits_the_check_to_one_run
    Dir.mktmpdir do |dir|
      write(dir, 'a')
      write(dir, 'b')
      assert_silent { check(dir, 'a/*.xml') }
      assert_silent { check(dir, 'b/*.xml') }
    end
  end

  private

  def write(dir, stage, name: '002-rollout.xml', id: '002', author: 'team')
    Dir.mkdir(File.join(dir, stage))
    File.write(File.join(dir, stage, name), <<~XML)
      <databaseChangeLog xmlns="http://www.liquibase.org/xml/ns/dbchangelog" logicalFilePath="#{name}">
        <changeSet id="#{id}" author="#{author}"><sql>SELECT 1</sql></changeSet>
      </databaseChangeLog>
    XML
  end

  def check(dir, pattern = '*/*.xml')
    name = "check_#{SecureRandom.hex(4)}"
    Pgtk::LiquicheckTask.new(name) do |task|
      task.dir = '.'
      task.pattern = pattern
    end
    Dir.stub(:pwd, dir) { Rake::Task[name].invoke }
  end
end
