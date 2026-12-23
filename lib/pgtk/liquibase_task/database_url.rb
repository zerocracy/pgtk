# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'uri'

# Translate the PostgreSQL URL supplied to a Rake task into JDBC and libpq settings.
module Pgtk::LiquibaseTask::DatabaseUrl
  OPTIONS = {
    'sslmode' => 'sslmode', 'application_name' => 'ApplicationName',
    'connect_timeout' => 'connectTimeout', 'options' => 'options'
  }.freeze
  private_constant :OPTIONS

  def self.config(value)
    uri = URI.parse(value)
    unless %w[postgres postgresql].include?(uri.scheme) && uri.host && %r{\A/[^/]+\z}.match?(uri.path) && !uri.fragment
      raise(ArgumentError, 'DATABASE_URL must identify a PostgreSQL host and database')
    end
    query = options(uri.query)
    config = credentials(uri, query)
    raise(ArgumentError, 'Unsupported DATABASE_URL connection option') unless (query.keys - OPTIONS.keys).empty?
    port = uri.port || 5432
    raise(ArgumentError, 'Invalid PostgreSQL port in DATABASE_URL') unless (1..65_535).cover?(port)
    path = uri.path.gsub('+', '%2B')
    jdbc = "jdbc:postgresql://#{uri.host}:#{port}#{path}"
    target = "postgresql://#{path}"
    config.merge!('host' => uri.hostname, 'port' => port, 'dbname' => decode(path.delete_prefix('/')))
    config['url'] = query.empty? ? jdbc : "#{jdbc}?#{encode(query.transform_keys { |key| OPTIONS.fetch(key) })}"
    config['dump_url'] = query.empty? ? target : "#{target}?#{encode(query)}"
    { 'pgsql' => config }
  rescue URI::Error
    raise(ArgumentError, 'Invalid PostgreSQL DATABASE_URL', cause: nil)
  end

  def self.options(query)
    (query || '').split('&').to_h do |pair|
      key, val = pair.split('=', 2)
      raise(ArgumentError, 'DATABASE_URL contains an invalid query option') unless val
      [decode(key), decode(val)]
    end
  end

  def self.credentials(uri, query)
    user = query.delete('user') || (decode(uri.user) if uri.user) || ENV.fetch('PGUSER', nil)
    raise(ArgumentError, 'DATABASE_URL or PGUSER must supply the database user') unless user && !user.empty?
    {
      'user' => user,
      'password' => query.delete('password') || (decode(uri.password) if uri.password) || ENV.fetch('PGPASSWORD', '')
    }
  end

  def self.decode(value)
    raise(ArgumentError, 'Invalid percent encoding in DATABASE_URL') if /%(?![[:xdigit:]]{2})/.match?(value)
    URI::DEFAULT_PARSER.unescape(value)
  end

  def self.encode(values)
    URI.encode_www_form(values).gsub('+', '%20')
  end
  private_class_method :credentials, :options, :decode, :encode
end
