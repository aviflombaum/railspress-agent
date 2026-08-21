# frozen_string_literal: true

require_relative "test_helper"

class ProjectConfigurationTest < Minitest::Test
  SCRIPT = ROOT.join("scripts", "check-project-config").freeze
  TRUST_SCRIPT = ROOT.join("scripts", "trust-project-config").freeze

  def check(home, start)
    result = run_command(SCRIPT, "--start", start, home:)
    payload = JSON.parse(result.stdout)
    [result, payload]
  rescue JSON::ParserError => error
    flunk("validator did not return JSON: #{error.message}\n#{result&.stdout}\n#{result&.stderr}")
  end

  def trust(home, start, replace: false)
    arguments = [TRUST_SCRIPT, "--start", start]
    arguments << "--replace" if replace
    result = run_command(*arguments, home:)
    payload = JSON.parse(result.stdout)
    [result, payload]
  rescue JSON::ParserError => error
    flunk("trust helper did not return JSON: #{error.message}\n#{result&.stdout}\n#{result&.stderr}")
  end

  def test_accepts_https_local_ports_custom_mounts_and_unknown_keys
    with_isolated_home do |home|
      projects = home.join("projects")
      cases = [
        ["https", "https://blog.example.test", "https://blog.example.test/railspress/api/v1"],
        ["local", "http://localhost:3100", "http://localhost:3100/railspress/api/v1"],
        ["mount", "https://example.test/blog", "https://example.test/custom/cms/api/v1"]
      ]

      cases.each do |name, host, api_base|
        project = projects.join(name)
        write_manifest(project, host:, api_base:, token_file: "$HOME/.railspress/tokens/#{name}", extra: "  future_option: true\n")
        trust_result, = trust(home, project)
        assert trust_result.success?, trust_result.stderr
        result, payload = check(home, project)

        assert result.success?, result.stderr
        assert_equal "ok", payload.fetch("status")
        assert_equal host, payload.dig("railspress", "host")
        assert_equal api_base, payload.dig("railspress", "api_base")
        assert_equal home.join(".railspress", "tokens", name).to_s, payload.dig("railspress", "token_path")
      end
    end
  end

  def test_reports_missing_required_fields_and_malformed_frontmatter
    with_isolated_home do |home|
      %w[host api_base token_file].each do |missing|
        project = home.join("missing-#{missing}")
        values = {
          "host" => "https://blog.example.test",
          "api_base" => "https://blog.example.test/railspress/api/v1",
          "token_file" => "$HOME/.railspress/tokens/blog.example.test"
        }.reject { |key, _| key == missing }
        project.mkpath
        project.join("RAILSPRESS.md").write(<<~MARKDOWN)
          ---
          railspress:
          #{values.map { |key, value| "  #{key}: #{value}" }.join("\n")}
          ---
        MARKDOWN

        result, payload = check(home, project)
        assert_equal 2, result.status.exitstatus
        assert_equal "invalid", payload.fetch("status")
        assert payload.fetch("errors").any? { |message| message.include?(missing) }
      end

      malformed = home.join("malformed")
      malformed.mkpath
      malformed.join("RAILSPRESS.md").write("---\nrailspress: [broken\n---\n")
      result, payload = check(home, malformed)
      assert_equal 2, result.status.exitstatus
      assert_equal "invalid", payload.fetch("status")
      refute_empty payload.fetch("errors")
    end
  end

  def test_rejects_unsafe_urls_and_token_paths
    with_isolated_home do |home|
      invalid_cases = {
        "host-scheme" => ["file:///tmp/blog", "https://blog.example.test/api/v1", "$HOME/.railspress/tokens/site"],
        "api-scheme" => ["https://blog.example.test", "ssh://blog.example.test/api/v1", "$HOME/.railspress/tokens/site"],
        "relative-token" => ["https://blog.example.test", "https://blog.example.test/api/v1", ".tokens/site"],
        "outside-home" => ["https://blog.example.test", "https://blog.example.test/api/v1", home.join("other", "site").to_s],
        "repository-local" => ["https://blog.example.test", "https://blog.example.test/api/v1", ROOT.join("token").to_s]
      }

      invalid_cases.each do |name, (host, api_base, token_file)|
        project = home.join(name)
        write_manifest(project, host:, api_base:, token_file:)
        result, payload = check(home, project)
        assert_equal 2, result.status.exitstatus, "expected #{name} to be invalid"
        assert_equal "invalid", payload.fetch("status")
        refute_empty payload.fetch("errors")
      end

      repository_inside_token_root = home.join(".railspress", "tokens", "project-checkout")
      write_manifest(
        repository_inside_token_root,
        token_file: "$HOME/.railspress/tokens/project-checkout/credential"
      )
      result, payload = check(home, repository_inside_token_root)
      assert_equal 2, result.status.exitstatus, "token_file must not point inside the project checkout"
      assert_equal "invalid", payload.fetch("status")
    end
  end

  def test_rejects_credentials_and_authorization_material_anywhere_in_manifest
    with_isolated_home do |home|
      forbidden_values = [
        api_token,
        bootstrap_token,
        "Authorization: Bearer placeholder-value",
        "token: token-looking-value"
      ]

      forbidden_values.each_with_index do |value, index|
        project = home.join("secret-#{index}")
        manifest = write_manifest(project)
        manifest.write("#{manifest.read}\n#{value}\n")
        result, payload = check(home, project)
        assert_equal 2, result.status.exitstatus
        assert_equal "invalid", payload.fetch("status")
        assert_no_secret_output result
      end
    end
  end

  def test_nearest_manifest_wins_during_upward_discovery
    with_isolated_home do |home|
      outer = home.join("project")
      inner = outer.join("packages", "publisher")
      leaf = inner.join("lib", "tasks")
      write_manifest(outer, host: "https://outer.example.test", token_file: "$HOME/.railspress/tokens/outer")
      inner_manifest = write_manifest(inner, host: "https://inner.example.test", token_file: "$HOME/.railspress/tokens/inner")
      leaf.mkpath

      trust_result, = trust(home, leaf)
      assert trust_result.success?, trust_result.stderr

      result, payload = check(home, leaf)

      assert result.success?, result.stderr
      assert_equal inner_manifest.to_s, payload.fetch("manifest_path")
      assert_equal "https://inner.example.test", payload.dig("railspress", "host")
    end
  end

  def test_absent_manifest_returns_structured_not_found_result
    with_isolated_home do |home|
      start = home.join("project", "nested")
      start.mkpath

      result, payload = check(home, start)

      assert_equal 3, result.status.exitstatus
      assert_equal "not_found", payload.fetch("status")
      assert_equal start.to_s, payload.fetch("start")
      refute payload.key?("railspress")
    end
  end
end
