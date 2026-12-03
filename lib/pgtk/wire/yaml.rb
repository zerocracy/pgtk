# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'yaml'
require_relative '../../pgtk'
require_relative 'direct'

module Pgtk::Wire; end

# Using configuration from YAML file.
#
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2019-2026 Yegor Bugayenko
# License:: MIT
class Pgtk::Wire::Yaml
  # Constructor.
  #
  # @param [String] file Path to the YAML configuration file
  # @param [String] node The root node name in the YAML file containing PostgreSQL configuration
  def initialize(file, node = 'pgsql')
    raise(ArgumentError, "The name of the file can't be nil") if file.nil?
    @file = file
    raise(ArgumentError, "The name of the node in the YAML file can't be nil") if node.nil?
    @node = node
  end

  # Create a new connection to PostgreSQL server.
  def connection
    raise(ArgumentError, "The file #{@file.inspect} not found") unless File.exist?(@file)
    cfg = ::YAML.load_file(@file)
    raise(ArgumentError, "The root of YAML file #{@file.inspect} must be a mapping") unless cfg.is_a?(Hash)
    raise(ArgumentError, "The node '#{@node}' not found in YAML file #{@file.inspect}") unless cfg.key?(@node)
    node = cfg[@node]
    raise(ArgumentError, "The node '#{@node}' in YAML file #{@file.inspect} must be a mapping") unless node.is_a?(Hash)
    Pgtk::Wire::Direct.new(
      host: node['host'],
      port: node['port'],
      dbname: node['dbname'],
      user: node['user'],
      password: node['password']
    ).connection
  end
end
