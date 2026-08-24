# frozen_string_literal: true

require_relative "test_helper"
require "rbconfig"
require "stringio"
require "pty"
require "timeout"
require_relative "../lib/railspress_agent"

class CliTest < Minitest::Test
  TestTerminal = Struct.new(:answer, :output) do
    def write(value) = output << value
    def puts(value) = output << "#{value}\n"
    def flush = nil
    def gets(*) = answer
  end

  def run_cli(arguments, home:, input: StringIO.new, http_client: nil, terminal: :auto)
    output = StringIO.new
    error = StringIO.new
    status = RailspressAgent::CLI.new(
      arguments,
      environment: sanitized_environment(home:),
      input:,
      output:,
      error:,
      terminal:,
      http_client:
    ).run
    [status, output.string, error.string]
  end

  def test_version_and_help_are_stable
    with_isolated_home do |home|
      status, output, error = run_cli(["version"], home:)
      assert_equal 0, status
      assert_equal "#{RailspressAgent::VERSION}\n", output
      assert_empty error

      status, output, error = run_cli(["--version"], home:)
      assert_equal 0, status
      assert_equal "#{RailspressAgent::VERSION}\n", output
      assert_empty error

      status, output, = run_cli(["help"], home:)
      assert_equal 0, status
      assert_includes output, "migrate-source-install"
      assert_includes output, "token store TOKEN_FILE"
      assert_includes output, "--non-interactive"

      status, output, error = run_cli(["help", "onboard"], home:)
      assert_equal 0, status
      assert_includes output, "exchange_outcome_unknown"
      assert_empty error

      status, output, error = run_cli(["help", "connect"], home:)
      assert_equal 0, status
      assert_includes output, "Agent Setup Key"
      assert_includes output, "never replaced"
      assert_empty error
    end
  end

  def test_unknown_command_help_is_rejected
    with_isolated_home do |home|
      status, output, error = run_cli(["help", "unknown"], home:)
      assert_equal 64, status
      assert_empty output
      assert_includes error, "unknown help command"
    end
  end

  def test_interaction_modes_are_mutually_exclusive
    with_isolated_home do |home|
      status, _output, error = run_cli([
        "install", "codex", "--source", ROOT.to_s,
        "--interactive", "--non-interactive"
      ], home:)

      assert_equal 64, status
      assert_match(/only one interaction mode/i, error)
    end
  end

  def test_source_install_and_doctor_json
    with_isolated_home do |home|
      status, install_output, = run_cli(["install", "codex", "--source", ROOT.to_s], home:)
      assert_equal 0, status
      assert_includes install_output, "RailsPress CLI:"
      assert_includes install_output, "Coding-agent skills: Codex"
      assert_includes install_output, "railspress-agent connect"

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

      status, output, error = run_cli(["doctor", "--start", project.to_s], home:)
      assert_equal 0, status
      assert_empty error
      assert_includes output, "Codex skill: ok"
      assert_includes output, "Project connection: ok"
    end
  end

  def test_unknown_command_has_usage_exit_status
    with_isolated_home do |home|
      status, _output, error = run_cli(["wat"], home:)
      assert_equal 64, status
      assert_includes error, "unknown command"
    end
  end

  def test_failed_source_install_does_not_edit_the_requested_profile
    with_isolated_home do |home|
      profile = home.join(".zshrc")
      status, _output, error = run_cli([
        "install", "all", "--source", home.to_s,
        "--add-to-path", "--profile", profile.to_s
      ], home:)

      refute_equal 0, status
      refute profile.exist?
      assert_match(/not an executable RailsPress Agent command|not a RailsPress Agent source checkout/i, error)
    end
  end

  def test_source_install_automatically_reads_consent_from_the_controlling_terminal
    with_isolated_home do |home|
      railspress = home.join(".railspress")
      railspress.mkpath
      railspress.chmod(0o755)
      codex_home = home.join("codex")
      paths = RailspressAgent::Paths.new(environment: sanitized_environment(home:))
      environment = sanitized_environment(home:, extra: {
        "CODEX_HOME" => codex_home,
        "CI" => "false",
        "PATH" => "#{paths.bin_root}#{File::PATH_SEPARATOR}#{ENV.fetch("PATH")}",
        "SHELL" => "/bin/zsh"
      })
      output = +""
      status = nil

      Timeout.timeout(10) do
        PTY.spawn(
          environment,
          RbConfig.ruby,
          ROOT.join("bin", "railspress-agent").to_s,
          "install", "codex", "--source", ROOT.to_s
        ) do |reader, writer, pid|
          until output.include?("Change permissions to 0700?")
            output << reader.readpartial(1024)
          end
          writer.write("yes\n")
          begin
            loop { output << reader.readpartial(1024) }
          rescue Errno::EIO, EOFError
            Process.wait(pid)
            status = $?
          end
        end
      end

      assert status&.success?, output
      assert_mode 0o700, railspress
      assert codex_home.join("skills", "railspress", "SKILL.md").readable?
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

  def test_prime_json_uses_trusted_token_and_emits_validated_payload
    with_isolated_home do |home|
      project, context = trusted_project(home)
      RailspressAgent::TokenStore.new(destination: context.canonical_token_path, home: context.home).write(api_token)
      http = fixture_http

      status, output, error = run_cli(["prime", "--json", "--start", project.to_s], home:, http_client: http)

      assert_equal 0, status
      assert_empty error
      payload = JSON.parse(output)
      assert_equal "ok", payload.fetch("status")
      assert_equal "v1", payload.dig("data", "version")
      assert_equal "https://blog.example.test/railspress/api/v1/posts", payload.dig("resolved_endpoints", "posts")
    end
  end

  def test_prime_json_failure_is_one_object_without_duplicate_stderr
    with_isolated_home do |home|
      project = home.join("project").tap(&:mkpath)
      write_manifest(project)
      http = RailspressAgent::HttpClient.new(transport: ->(**) { flunk("network was used") })

      status, output, error = run_cli(["prime", "--json", "--start", project.to_s], home:, http_client: http)

      assert_equal 5, status
      assert_empty error
      assert_equal 1, output.lines.length
      payload = JSON.parse(output)
      assert_equal "error", payload.fetch("status")
      assert_equal "untrusted", payload.fetch("code")
    end
  end

  def test_api_json_option_errors_are_one_object_without_stderr
    with_isolated_home do |home|
      %w[prime onboard].each do |command|
        status, output, error = run_cli([command, "--json", "--bad"], home:)
        assert_equal 64, status
        assert_empty error
        assert_equal 1, output.lines.length
        payload = JSON.parse(output)
        assert_equal "usage", payload.fetch("code")
        assert_equal RailspressAgent::Onboarding::MILESTONES.sort, payload.fetch("milestones").keys.sort if command == "onboard"
      end
    end
  end

  def test_prime_output_redacts_server_reflected_credentials_and_terminal_controls
    with_isolated_home do |home|
      project, context = trusted_project(home)
      RailspressAgent::TokenStore.new(destination: context.canonical_token_path, home: context.home).write(api_token)
      payload = parse_json_fixture("prime_current.json")
      payload["data"]["key"]["name"] = "unsafe\e]0;title\a #{api_token}"
      payload["data"]["future_additive_field"] = { "reflected" => "Authorization: Bearer #{api_token}" }
      http = RailspressAgent::HttpClient.new(transport: ->(**) {
        { status: 200, content_type: "application/json", body: JSON.generate(payload) }
      })

      status, output, error = run_cli(["prime", "--json", "--start", project.to_s], home:, http_client: http)
      assert_equal 0, status
      assert_empty error
      refute_match TOKEN_PATTERN, output
      refute_includes output, "Authorization: Bearer #{api_token}"

      status, output, error = run_cli(["prime", "--start", project.to_s], home:, http_client: http)
      assert_equal 0, status
      assert_empty error
      refute_match(/[\e\a]/, output)
      refute_match TOKEN_PATTERN, output
      assert_includes output, "Optional capabilities:"
    end
  end

  def test_untrusted_human_prime_error_includes_reviewable_values_and_trust_command
    with_isolated_home do |home|
      project = home.join("project").tap(&:mkpath)
      write_manifest(project)

      status, output, error = run_cli(["prime", "--start", project.to_s], home:)
      assert_equal 5, status
      assert_empty output
      assert_includes error, "Host: https://blog.example.test"
      assert_includes error, "API base: https://blog.example.test/railspress/api/v1"
      assert_includes error, "config trust --start DIR"
    end
  end

  def test_onboard_json_exchanges_stores_and_verifies
    with_isolated_home do |home|
      project, context = trusted_project(home)
      status, output, error = run_cli(
        ["onboard", "--json", "--start", project.to_s],
        home:,
        input: StringIO.new("#{bootstrap_token}\n"),
        http_client: fixture_http
      )

      assert_equal 0, status
      assert_empty error
      payload = JSON.parse(output)
      assert_equal true, payload.fetch("stored")
      assert_equal "v1", payload.dig("prime", "version")
      assert_secret_equal api_token, Pathname(context.canonical_token_path).read.strip
      assert_mode 0o600, context.canonical_token_path
    end
  end

  def test_onboard_json_partial_failure_has_all_milestones
    with_isolated_home do |home|
      project, = trusted_project(home)
      calls = 0
      http = RailspressAgent::HttpClient.new(transport: lambda do |**|
        calls += 1
        raise Net::ReadTimeout
      end)
      status, output, error = run_cli(
        ["onboard", "--json", "--start", project.to_s],
        home:,
        input: StringIO.new(bootstrap_token),
        http_client: http
      )

      assert_equal 11, status
      assert_equal 1, calls
      assert_empty error
      payload = JSON.parse(output)
      assert_equal "exchange_outcome_unknown", payload.fetch("code")
      assert_equal %w[exchange_succeeded prime_verified request_started stored], payload.fetch("milestones").keys.sort
      assert_equal true, payload.dig("milestones", "request_started")
      assert_equal false, payload.dig("milestones", "stored")
    end
  end

  def test_connect_approves_first_use_then_exchanges_stores_and_verifies
    with_isolated_home do |home|
      project = home.join("project").tap(&:mkpath)
      write_manifest(project)
      terminal = TestTerminal.new("yes\n", +"")

      status, output, error = run_cli(
        ["connect", "--json", "--start", project.to_s],
        home:,
        input: StringIO.new("#{bootstrap_token}\n"),
        http_client: fixture_http,
        terminal:
      )

      assert_equal 0, status
      assert_empty error
      payload = JSON.parse(output)
      assert_equal "created", payload.fetch("trust")
      assert_equal true, payload.fetch("stored")
      assert_equal "v1", payload.dig("prime", "version")
      assert_includes terminal.output, "Host: https://blog.example.test"
      assert_includes terminal.output, "Trust this connection"

      validation = RailspressAgent::ProjectConfig.validate(project.to_s, environment: sanitized_environment(home:))
      assert_equal 0, RailspressAgent::ProjectConfig.check_trust(validation).exit_status
      assert_secret_equal api_token, Pathname(validation.context.canonical_token_path).read.strip
    end
  end

  def test_connect_uses_existing_trust_without_prompting
    with_isolated_home do |home|
      project, context = trusted_project(home)

      status, output, error = run_cli(
        ["connect", "--json", "--start", project.to_s],
        home:,
        input: StringIO.new("#{bootstrap_token}\n"),
        http_client: fixture_http,
        terminal: nil
      )

      assert_equal 0, status
      assert_empty error
      assert_equal "unchanged", JSON.parse(output).fetch("trust")
      assert_secret_equal api_token, Pathname(context.canonical_token_path).read.strip
    end
  end

  def test_connect_declined_trust_does_not_read_bootstrap_or_use_network
    with_isolated_home do |home|
      project = home.join("project").tap(&:mkpath)
      write_manifest(project)
      input = StringIO.new("#{bootstrap_token}\n")
      http = RailspressAgent::HttpClient.new(transport: ->(**) { flunk("network was used") })

      status, output, error = run_cli(
        ["connect", "--json", "--start", project.to_s],
        home:,
        input:,
        http_client: http,
        terminal: TestTerminal.new("no\n", +"")
      )

      assert_equal 5, status
      assert_empty error
      assert_equal "approval_declined", JSON.parse(output).fetch("code")
      assert_equal 0, input.pos
      refute home.join(".railspress/bindings").exist?
    end
  end

  def test_connect_requires_a_terminal_for_first_use_approval
    with_isolated_home do |home|
      project = home.join("project").tap(&:mkpath)
      write_manifest(project)
      input = StringIO.new("#{bootstrap_token}\n")

      status, output, error = run_cli(
        ["connect", "--json", "--start", project.to_s],
        home:,
        input:,
        http_client: RailspressAgent::HttpClient.new(transport: ->(**) { flunk("network was used") }),
        terminal: nil
      )

      assert_equal 5, status
      assert_empty error
      payload = JSON.parse(output)
      assert_equal "approval_required", payload.fetch("code")
      assert_equal "https://blog.example.test/", payload.dig("normalized", "host")
      assert_equal 0, input.pos
    end
  end

  def test_connect_refuses_trust_mismatch_without_prompting_or_reading_bootstrap
    with_isolated_home do |home|
      project, = trusted_project(home)
      write_manifest(project, host: "https://changed.example.test", token_file: "$HOME/.railspress/tokens/blog.example.test")
      input = StringIO.new("#{bootstrap_token}\n")

      status, output, error = run_cli(
        ["connect", "--json", "--start", project.to_s],
        home:,
        input:,
        http_client: RailspressAgent::HttpClient.new(transport: ->(**) { flunk("network was used") }),
        terminal: TestTerminal.new("yes\n", +"")
      )

      assert_equal 6, status
      assert_empty error
      assert_equal "trust_mismatch", JSON.parse(output).fetch("code")
      assert_equal 0, input.pos
    end
  end

  def test_connect_refuses_an_existing_api_token
    with_isolated_home do |home|
      project = home.join("project").tap(&:mkpath)
      write_manifest(project)
      environment = sanitized_environment(home:)
      validation = RailspressAgent::ProjectConfig.validate(project.to_s, environment:)
      context = validation.context
      RailspressAgent::TokenStore.new(destination: context.canonical_token_path, home: context.home).write(api_token)
      input = StringIO.new("#{bootstrap_token}\n")

      status, output, error = run_cli(
        ["connect", "--json", "--start", project.to_s],
        home:,
        input:,
        http_client: RailspressAgent::HttpClient.new(transport: ->(**) { flunk("network was used") })
      )

      assert_equal 5, status
      assert_empty error
      assert_equal "token_exists", JSON.parse(output).fetch("code")
      assert_equal 0, input.pos
      refute Pathname(context.binding_path).exist?
    end
  end

  private

  def trusted_project(home)
    project = home.join("project").tap(&:mkpath)
    write_manifest(project)
    environment = sanitized_environment(home:)
    validation = RailspressAgent::ProjectConfig.validate(project.to_s, environment:)
    result = RailspressAgent::ProjectConfig.trust(validation)
    assert_equal 0, result.exit_status
    [project, result.context]
  end

  def fixture_http
    RailspressAgent::HttpClient.new(transport: lambda do |method:, **|
      if method == :post
        body = ROOT.join("test/fixtures/api/bootstrap_exchange_201.json").read.sub("__RUNTIME_API_TOKEN__", api_token)
        { status: 201, content_type: "application/json", body: }
      else
        { status: 200, content_type: "application/json", body: JSON.generate(parse_json_fixture("prime_minimal_v1.json")) }
      end
    end)
  end
end
