# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative 'test__helper'

class TestLiquibaseDumpBackend < Pgtk::Test
  def task(mode, commands, history, schema)
    name = SecureRandom.hex
    task =
      Pgtk::LiquibaseTask.new(name) do |t|
        t.master = File.join(__dir__, '../test-resources/master.xml')
        t.yaml = { 'pgsql' => { 'url' => 'jdbc:postgresql:test', 'user' => 'postgres', 'password' => 'test' } }
        t.docker = mode
        t.schema = schema
      end
    task.define_singleton_method(:qbash) do |cmd, **_opts|
      history << cmd
      ['', commands.include?(cmd) ? 0 : 1]
    end
    task.define_singleton_method(:migrate) { |_yml| history << :migrate }
    task.define_singleton_method(:pgdump) do |*|
      history << :local
      'schema'
    end
    task.define_singleton_method(:dockerdump) do |*|
      history << :docker
      'schema'
    end
    Rake::Task[name]
  end
  private :task

  def test_rejects_an_unavailable_backend
    Dir.mktmpdir do |dir|
      schema = File.join(dir, 'schema.sql')
      [
        [:never, ['docker -v'], ArgumentError, 'pg_dump'],
        [:always, ['pg_dump -V'], ArgumentError, 'Docker'],
        [:maybe, [], IOError, 'schema']
      ].each do |mode, available, error, message|
        history = []
        assert_includes(assert_raises(error) { task(mode, available, history, schema).invoke }.message, message)
        refute_includes(history, :migrate)
        refute_path_exists(schema)
      end
    end
  end

  def test_uses_the_selected_backend_after_migration
    Dir.mktmpdir do |dir|
      schema = File.join(dir, 'schema.sql')
      [
        [:maybe, ['pg_dump -V', 'docker -v'], :local],
        [:maybe, ['docker -v'], :docker],
        [:never, ['pg_dump -V'], :local],
        [:always, ['pg_dump -V', 'docker -v'], :docker]
      ].each do |mode, available, backend|
        history = []
        task(mode, available, history, schema).invoke
        assert_equal([:migrate, backend], history.grep(Symbol))
        assert_equal('schema', File.read(schema))
      end
    end
  end

  def test_skips_probes_without_a_schema
    history = []
    task(:never, [], history, nil).invoke
    assert_equal([:migrate], history)
  end
end
