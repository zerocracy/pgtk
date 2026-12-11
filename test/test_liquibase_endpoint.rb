# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative 'test__helper'

class TestLiquibaseEndpoint < Pgtk::Test
  def configure(cfg, schema)
    name = SecureRandom.hex
    task =
      Pgtk::LiquibaseTask.new(name) do |t|
        t.master = File.join(__dir__, '../test-resources/master.xml')
        t.yaml = { 'pgsql' => cfg }
        t.schema = schema
        t.docker = :never
        t.quiet = true
      end
    yield(task) if block_given?
    Rake::Task[name].invoke
  end
  private :configure

  def test_dumps_the_migrated_database
    fake_config do |file|
      cfg = YAML.load_file(file).fetch('pgsql').slice('url', 'user', 'password')
      schema = File.join(File.dirname(file), 'url-schema.sql')
      configure(cfg, schema)
      assert_includes(File.read(schema), 'CREATE TABLE public.book')
      assert_equal(%w[password url user], cfg.keys.sort)
    end
  end

  def test_fills_missing_fields_only
    [
      ['jdbc:postgresql://[::1]:5540/blue%2Bgreen', { 'port' => 6543 }, ['::1', 6543, 'blue+green']],
      ['jdbc:postgresql:reports', { 'host' => '/tmp/postgres' }, ['/tmp/postgres', 5432, 'reports']],
      ['jdbc:postgresql://db.example/', {}, ['db.example', 5432, 'reporter']],
      ['jdbc:postgresql://db.example/?user=observer', {}, ['db.example', 5432, 'observer']]
    ].each do |url, overrides, expected|
      cfg = { 'url' => url, 'user' => 'reporter', 'password' => 'secret' }.merge(overrides)
      events = []
      configure(cfg, 'unwritten.sql') do |task|
        task.define_singleton_method(:migrate) { |yml| events << yml.fetch('pgsql').fetch('url') }
        task.define_singleton_method(:dump) { |yml| events << yml.fetch('pgsql').values_at('host', 'port', 'dbname') }
      end
      assert_equal([url, expected], events)
    end
  end

  def test_rejects_ambiguous_endpoints
    ['jdbc:postgresql://one:5432,two:5433/reports', 'jdbc:postgresql:reports?socketFactory=custom'].each do |url|
      cfg = { 'url' => url, 'user' => 'reporter', 'password' => 'secret' }
      events = []
      error =
        assert_raises(ArgumentError) do
          configure(cfg, 'unwritten.sql') do |task|
            task.define_singleton_method(:migrate) { |_| events << :migrate }
            task.define_singleton_method(:dump) { |_| events << :dump }
          end
        end
      assert_match(/pgsql\.host/, error.message)
      refute_includes(error.message, 'secret')
      assert_empty(events)
    end
  end
end
