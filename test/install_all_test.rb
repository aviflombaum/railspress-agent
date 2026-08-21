# frozen_string_literal: true

require_relative "test_helper"

class InstallAllTest < Minitest::Test
  SCRIPT = ROOT.join("scripts", "install-all").freeze

  def test_installs_both_adapters
    with_isolated_home do |home|
      codex_home = home.join("codex")
      claude_home = home.join("claude")
      result = run_command(
        SCRIPT,
        home:,
        env: {"CODEX_HOME" => codex_home, "CLAUDE_HOME" => claude_home}
      )

      assert result.success?, result.stderr
      assert codex_home.join("skills", "railspress", "SKILL.md").readable?
      assert claude_home.join("skills", "railspress", "SKILL.md").readable?
      assert_no_secret_output result
    end
  end

  def test_propagates_child_failure_without_claiming_full_success
    with_isolated_home do |home|
      codex_home = home.join("codex")
      claude_home = home.join("claude")
      target = codex_home.join("skills", "railspress")
      target.mkpath
      target.join("keep").write("user data")

      result = run_command(
        SCRIPT,
        home:,
        env: {"CODEX_HOME" => codex_home, "CLAUDE_HOME" => claude_home}
      )

      refute result.success?
      assert_equal "user data", target.join("keep").read
      refute claude_home.join("skills", "railspress").exist?
      refute_match(/installed all|successfully installed all/i, "#{result.stdout}\n#{result.stderr}")
    end
  end
end
