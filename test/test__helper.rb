# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

$stdout.sync = true

require 'simplecov'
require 'simplecov-cobertura'
unless SimpleCov.coverage_running? || ENV['PICKS'] || ENV['GITHUB_WORKFLOW'] == 'docker'
  SimpleCov.command_name('test')
  SimpleCov.formatter = SimpleCov::Formatter::MultiFormatter.new(
    [
      SimpleCov::Formatter::HTMLFormatter,
      SimpleCov::Formatter::CoberturaFormatter
    ]
  )
  SimpleCov.minimum_coverage(90)
  SimpleCov.minimum_coverage_by_file(85)
  SimpleCov.start do
    add_filter 'test/'
    add_filter 'vendor/'
    add_filter 'target/'
    track_files 'lib/**/*.rb'
    track_files '*.rb'
  end
end

require 'minitest/autorun'
require 'minitest/mock'
require 'minitest/reporters'
require 'minitest/stub_const'
Minitest::Reporters.use!([Minitest::Reporters::SpecReporter.new(fail_fast: true)])
Minitest.load(:minitest_reporter)

require 'logger'
require 'loog'
require 'rake'
require 'rake/tasklib'
require 'securerandom'
require_relative '../lib/pgtk'
require_relative '../lib/pgtk/liquibase_task'
require_relative '../lib/pgtk/pgsql_task'

class Pgtk::Test < Minitest::Test
  def fake_config(id: SecureRandom.hex(8))
    Dir.mktmpdir do |dir|
      f = File.join(dir, 'cfg.yml')
      pgsql = "pgsql#{id}"
      Rake::Task[pgsql].clear if Rake::Task.task_defined?(pgsql)
      Pgtk::PgsqlTask.new(pgsql) do |t|
        t.dir = File.join(dir, 'pgsql')
        t.user = 'hello'
        t.password = 'A B C привет ! & | !'
        t.dbname = 'test'
        t.yaml = f
        t.quiet = true
      end
      Rake::Task[pgsql].reenable
      Rake::Task[pgsql].invoke
      lb = "liquibase#{id}"
      Rake::Task[lb].clear if Rake::Task.task_defined?(lb)
      Pgtk::LiquibaseTask.new(lb) do |t|
        t.master = File.join(__dir__, '../test-resources/master.xml')
        t.yaml = f
        t.quiet = true
      end
      Rake::Task[lb].reenable
      Rake::Task[lb].invoke
      assert_path_exists(f)
      yield(f)
    ensure
      stop(File.join(dir, 'pgsql'))
    end
  end

  def fake_pool(size = 1, log: Loog::NULL)
    fake_config do |f|
      pool = Pgtk::Pool.new(Pgtk::Wire::Yaml.new(f), max: size, log: log)
      pool.start!
      yield(pool)
    end
  end

  private

  # Stop the PostgreSQL server the 'pgsql' task started locally in +home+,
  # before Dir.mktmpdir removes it, since the server is otherwise stopped only
  # when the process exits and keeps writing into a directory that is gone.
  # INT is a fast shutdown, which doesn't wait for the pool's connections.
  # It goes to the postmaster PostgreSQL names in 'postmaster.pid', since the
  # PID in 'pid' is the 'sh' that Process.spawn puts in between whenever the
  # command line carries an escaped '-c' setting; that 'sh' ends with it.
  # If the server is still there half a minute later, it gets KILL.
  def stop(home)
    file = File.join(home, 'pid')
    return unless File.exist?(file)
    spawned = Integer(File.read(file))
    postmaster = File.join(home, 'postmaster.pid')
    main = File.exist?(postmaster) ? Integer(File.readlines(postmaster).first) : spawned
    signal('INT', main)
    return if gone?([main, spawned], 30)
    signal('KILL', main)
    gone?([main, spawned], 10)
  end

  def signal(name, pid)
    Process.kill(name, pid)
  rescue Errno::ESRCH, Errno::EPERM
    nil
  end

  # Whether +pid+ is one of our processes that still runs; another user's
  # process that has taken over the number doesn't count.
  def running?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::ESRCH, Errno::EPERM
    false
  end

  # Wait up to +seconds+ for all of +pids+ to exit, and tell whether they did.
  def gone?(pids, seconds)
    deadline = Time.now + seconds
    loop do
      break true if pids.none? { |pid| running?(pid) }
      break false if Time.now > deadline
      sleep(0.05)
    end
  end
end
