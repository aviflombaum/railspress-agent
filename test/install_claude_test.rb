# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/installer_contract"

class InstallClaudeTest < Minitest::Test
  include InstallerContract

  def runtime = "claude"
end

