# frozen_string_literal: true

require 'rake'
# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'tmpdir'
require 'yaml'
require_relative '../lib/pgtk/liquibase_task'
require_relative '../lib/pgtk/pgsql_task'
require_relative 'test__helper'

# Liquibase rake task test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2017-2026 Yegor Bugayenko
# License:: MIT
class TestLiquibaseTask < Pgtk::Test
  def test_basic
    Dir.mktmpdir do |dir|
      Pgtk::PgsqlTask.new(:pgsql2) do |t|
        t.dir = File.join(dir, 'pgsql')
        t.user = 'hello'
        t.password = 'A B C привет ! & | !'
        t.dbname = 'test'
        t.yaml = File.join(dir, 'cfg.yml')
        t.quiet = true
      end
      Rake::Task['pgsql2'].invoke
      Pgtk::LiquibaseTask.new(:liquibase2) do |t|
        t.master = File.join(__dir__, '../test-resources/master.xml')
        t.yaml = ['file-is-absent', File.join(dir, 'cfg.yml'), 'another']
        t.quiet = true
        t.postgresql = '42.7.0'
        t.liquibase = '3.2.2'
        t.contexts = '!test'
      end
      Rake::Task['liquibase2'].invoke
    end
  end

  def test_latest_version
    Dir.mktmpdir do |dir|
      Pgtk::PgsqlTask.new(:pgsql) do |t|
        t.dir = File.join(dir, 'pgsql')
        t.user = 'xxx'
        t.password = 'xxx'
        t.dbname = 'xxx'
        t.yaml = File.join(dir, 'xxx.yml')
        t.quiet = true
      end
      Rake::Task['pgsql'].invoke
      Pgtk::LiquibaseTask.new(:liquibase) do |t|
        t.master = File.join(__dir__, '../test-resources/master.xml')
        t.yaml = File.join(dir, 'xxx.yml')
        t.postgresql = '42.7.15'
        t.liquibase = '5.0.4'
        t.quiet = true
      end
      Rake::Task['liquibase'].invoke
    end
  end

  def test_with_invalid_master_file
    Pgtk::LiquibaseTask.new(:lb) do |t|
      t.master = 'the-file-doesnt-exist.xml'
      t.yaml = { 'pgsql' => {} }
      t.quiet = true
    end
    assert_includes(
      assert_raises(StandardError) do
        Rake::Task['lb'].invoke
      end.message,
      'the-file-doesnt-exist.xml'
    )
  end

  def test_schema_dump
    Dir.mktmpdir do |dir|
      schema = File.join(dir, 'schema.sql')
      Pgtk::PgsqlTask.new(:pgsql_schema) do |t|
        t.dir = File.join(dir, 'pgsql')
        t.user = 'user'
        t.password = 'pass'
        t.dbname = 'db'
        t.yaml = File.join(dir, 'config.yml')
        t.quiet = true
      end
      Rake::Task['pgsql_schema'].invoke
      refute_path_exists(schema)
      Pgtk::LiquibaseTask.new(:liquibase_schema) do |t|
        t.master = File.join(__dir__, '../test-resources/master.xml')
        t.yaml = File.join(dir, 'config.yml')
        t.docker = ENV['GITHUB_WORKFLOW'] == 'docker' ? :always : :maybe
        t.schema = schema
        t.quiet = true
      end
      Rake::Task['liquibase_schema'].invoke
      assert_path_exists(schema)
      assert_match('CREATE TABLE public.book', File.read(schema))
    end
  end

  def test_schema_dump_preserves_its_input_files
    Dir.mktmpdir do |dir|
      master = File.join(dir, 'master.xml')
      config = File.join(dir, 'database.yml')
      File.write(master, '<databaseChangeLog/>')
      File.write(config, { 'pgsql' => { 'url' => 'jdbc:postgresql:app', 'user' => 'test', 'password' => '' } }.to_yaml)
      target = File.join(dir, 'dump.sql')
      File.link(config, target)
      aliasname = File.join(dir, 'missing', '..', 'master.xml')
      [[master, File.binread(master)], [aliasname, File.binread(master)], [target, File.binread(config)]]
        .each_with_index do |(output, original), index|
        name = :"colliding_dump_#{index}"
        task =
          Pgtk::LiquibaseTask.new(name) do |t|
            t.master = master
            t.yaml = [File.join(dir, 'absent.yml'), config]
            t.schema = output
          end
        task.stub(:migrate, ->(*) { flunk('migration started before checking its output') }) do
          assert_includes(assert_raises(ArgumentError) { Rake::Task[name].invoke }.message, 'refers to input file')
        end
        assert_equal(original, File.binread(File.expand_path(output)))
      end
    end
  end
end
