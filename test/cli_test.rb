# frozen_string_literal: true

require_relative "test_helper"
require "rbconfig"
require "stringio"
require_relative "../lib/railspress_agent"

class CliTest < Minitest::Test
  def run_cli(arguments, home:)
    output = StringIO.new
    error = StringIO.new
    status = RailspressAgent::CLI.new(
      arguments,
      environment: sanitized_environment(home:),
      input: StringIO.new,
      output:,
      error:
    ).run
    [status, output.string, error.string]
  end

  def test_version_and_help_are_stable
    with_isolated_home do |home|
      status, output, error = run_cli(["version"], home:)
      assert_equal 0, status
      assert_equal "#{RailspressAgent::VERSION}\n", output
      assert_empty error

      status, output, = run_cli(["help"], home:)
      assert_equal 0, status
      assert_includes output, "migrate-source-install"
      assert_includes output, "token store TOKEN_FILE"
    end
  end

  def test_source_install_and_doctor_json
    with_isolated_home do |home|
      status, = run_cli(["install", "codex", "--source", ROOT.to_s], home:)
      assert_equal 0, status

      project = home.join("project")
      project.mkpath
      write_manifest(project)
      status, trust_output, error = run_cli(["config", "trust", "--start", project.to_s], home:)
      assert_equal 0, status
      assert_empty error
      assert_equal "trusted", JSON.parse(trust_output).fetch("status")

      status, output, error = run_cli(["doctor", "--json", "--start", project.to_s], home:)
      assert_equal 0, status
      assert_empty error
      payload = JSON.parse(output)
      assert_equal "ok", payload.fetch("status")
      assert_equal "source", payload.fetch("mode")
      assert_nil payload.fetch("active")
      assert_equal "ok", payload.fetch("project").fetch("status")
    end
  end

  def test_unknown_command_has_usage_exit_status
    with_isolated_home do |home|
      status, _output, error = run_cli(["wat"], home:)
      assert_equal 64, status
      assert_includes error, "unknown command"
    end
  end

  def test_doctor_returns_actionable_nonzero_when_unmanaged
    with_isolated_home do |home|
      status, output, error = run_cli(["doctor", "--json"], home:)
      assert_equal 7, status
      assert_equal "unmanaged", JSON.parse(output).fetch("mode")
      assert_includes error, "doctor found"
    end
  end

  def test_token_store_uses_stdin_and_scrubs_secret_environment
    with_isolated_home do |home|
      target = home.join(".railspress/tokens/site.example.test")
      token = api_token("cli")
      result = run_command(
        RbConfig.ruby,
        ROOT.join("bin/railspress-agent"),
        "token", "store", target,
        home:,
        stdin: "#{token}\n",
        env: { "RAILSPRESS_BOOTSTRAP_TOKEN" => bootstrap_token("transient") }
      )

      assert result.success?, result.stderr
      assert_secret_equal token, target.read.strip
      assert_mode 0o600, target
      assert_no_secret_output result
    end
  end
end
