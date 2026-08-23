# frozen_string_literal: true

require_relative "../../scripts/lib/project_config"

module RailspressAgent
  module ProjectConfig
    Result = RailsPressProjectConfig::Result
    Context = RailsPressProjectConfig::Context

    module_function

    def parse_start(...) = RailsPressProjectConfig.parse_start(...)
    def validate(...) = RailsPressProjectConfig.validate(...)
    def check_trust(...) = RailsPressProjectConfig.check_trust(...)
    def trust(...) = RailsPressProjectConfig.trust(...)
  end
end
