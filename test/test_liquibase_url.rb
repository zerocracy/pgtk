# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'uri'
require_relative '../lib/pgtk/liquibase_task'
require_relative 'test__helper'

class TestLiquibaseUrl < Pgtk::Test
  def test_migrates_and_dumps_from_a_url
    fake_config do |file|
      conf = YAML.load_file(file).fetch('pgsql')
      userinfo = "#{conf.fetch('user')}:#{URI.encode_www_form_component(conf.fetch('password')).gsub('+', '%20')}"
      url = "postgres://#{userinfo}@#{conf.fetch('host')}:#{conf.fetch('port')}/test?sslmode=disable"
      refute_includes(userinfo, ' ')
      Dir.mktmpdir do |dir|
        xml = File.join(dir, 'master.xml')
        File.write(xml, <<~XML)
          <databaseChangeLog xmlns="http://www.liquibase.org/xml/ns/dbchangelog"
            xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
            xsi:schemaLocation="http://www.liquibase.org/xml/ns/dbchangelog http://www.liquibase.org/xml/ns/dbchangelog/dbchangelog-3.1.xsd">
            <changeSet id="url" author="test"><sql>CREATE TABLE url_migration (id int)</sql></changeSet>
          </databaseChangeLog>
        XML
        schema = File.join(dir, 'schema.sql')
        name = :migrate_with_url
        Pgtk::LiquibaseTask.new(name) do |task|
          task.master = xml
          task.schema = schema
          task.quiet = true
        end
        with_url(url) { Rake::Task[name].invoke }
        assert_includes(File.read(schema), 'CREATE TABLE public.url_migration')
      end
    end
  end

  def test_preserves_explicit_yaml
    fake_config do |file|
      Pgtk::LiquibaseTask.new(:explicit_url_config) do |task|
        task.master = File.expand_path('../test-resources/master.xml', __dir__)
        task.yaml = file
        task.quiet = true
      end
      with_url('malformed') { Rake::Task[:explicit_url_config].invoke }
      assert_path_exists(file)
    end
  end

  def test_translates_url_options
    config = Pgtk::LiquibaseTask::DatabaseUrl.config(
      'postgresql://u%2B:p%3A%40@[::1]/db+name?application_name=a%20b&connect_timeout=3'
    ).fetch('pgsql')
    assert_equal(['u+', 'p:@', '::1', 5432, 'db+name'], config.values_at('user', 'password', 'host', 'port', 'dbname'))
    assert_equal('jdbc:postgresql://[::1]:5432/db%2Bname?ApplicationName=a%20b&connectTimeout=3', config['url'])
    assert_equal('postgresql:///db%2Bname?application_name=a%20b&connect_timeout=3', config['dump_url'])
    error = assert_raises(ArgumentError) { Pgtk::LiquibaseTask::DatabaseUrl.config('postgres://u:private@host:xx/db') }
    assert_equal('Invalid PostgreSQL DATABASE_URL', error.message)
    refute_includes(error.message, 'private')
    assert_raises(ArgumentError) { Pgtk::LiquibaseTask::DatabaseUrl.config('postgres://u@host/db?bogus=1') }
  end

  private

  def with_url(url)
    previous = ENV.fetch('DATABASE_URL', nil)
    ENV['DATABASE_URL'] = url
    yield
  ensure
    ENV['DATABASE_URL'] = previous
  end
end
