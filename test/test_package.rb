# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'open3'
require 'tmpdir'
require_relative 'test__helper'

class TestPackage < Pgtk::Test
  def test_loads_the_manifest_outside_the_checkout
    Dir.mktmpdir do |dir|
      files, status = Open3.capture2(
        RbConfig.ruby, '-e', 'puts Gem::Specification.load(ARGV.fetch(0)).files',
        File.expand_path('../pgtk.gemspec', __dir__), chdir: dir
      )
      assert_predicate(status, :success?)
      assert_includes(files.lines.map(&:chomp), 'lib/pgtk/liquicheck_task.rb')
      assert_includes(files.lines.map(&:chomp), 'resources/pom.xml')
    end
  end
end
