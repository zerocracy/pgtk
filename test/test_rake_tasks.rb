# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'fileutils'
require 'open3'
require 'tmpdir'
require_relative 'test__helper'

class TestRakeTasks < Pgtk::Test
  def test_preserves_coverage_when_listing_tasks
    Dir.mktmpdir do |dir|
      FileUtils.cp(File.expand_path('../Rakefile', __dir__), dir)
      FileUtils.mkdir_p(File.join(dir, 'coverage'))
      report = File.join(dir, 'coverage', 'index.html')
      File.write(report, 'previous report')
      [%w[--tasks], %w[--dry-run test]].each do |args|
        out, status = Open3.capture2e(Gem.ruby, '-S', 'rake', *args, chdir: dir)
        assert_predicate(status, :success?, out)
        assert_path_exists(report)
        assert_equal('previous report', File.read(report))
      end
    end
  end
end
