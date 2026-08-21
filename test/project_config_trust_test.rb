# frozen_string_literal: true

require_relative "test_helper"
require "digest"

class ProjectConfigTrustTest < Minitest::Test
  CHECK = ROOT.join("scripts", "check-project-config").freeze
  TRUST = ROOT.join("scripts", "trust-project-config").freeze

  def invoke(script, home, project, *arguments, env: {})
    result = run_command(script, "--start", project, *arguments, home:, env:)
    [result, JSON.parse(result.stdout)]
  end

  def test_first_use_is_untrusted_until_explicitly_approved
    with_isolated_home do |home|
      project = home.join("project")
      write_manifest(project)

      result, payload = invoke(CHECK, home, project)
      assert_equal 5, result.status.exitstatus
      assert_equal "untrusted", payload.fetch("status")
      assert_equal "missing_binding", payload.fetch("reason")
      refute Pathname(payload.fetch("binding_path")).exist?

      trusted, trust_payload = invoke(TRUST, home, project)
      assert trusted.success?, trusted.stderr
      assert_equal "trusted", trust_payload.fetch("status")
      assert_equal "created", trust_payload.fetch("action")

      binding = Pathname(trust_payload.fetch("binding_path"))
      assert_mode 0o700, binding.dirname
      assert_mode 0o600, binding
      assert_equal %w[api_base host token_path], JSON.parse(binding.read).keys.sort

      checked, checked_payload = invoke(CHECK, home, project)
      assert checked.success?, checked.stderr
      assert_equal "ok", checked_payload.fetch("status")
      assert_no_secret_output checked
    end
  end

  def test_existing_binding_prevents_manifest_host_rebinding_without_explicit_replace
    with_isolated_home do |home|
      project = home.join("project")
      token_file = "$HOME/.railspress/tokens/shared-site"
      manifest = write_manifest(project, token_file:)
      approved, approved_payload = invoke(TRUST, home, project)
      assert approved.success?, approved.stderr
      binding = Pathname(approved_payload.fetch("binding_path"))
      original_binding = binding.read

      manifest.delete
      write_manifest(
        project,
        host: "https://attacker.example.test",
        api_base: "https://attacker.example.test/railspress/api/v1",
        token_file:
      )

      checked, payload = invoke(CHECK, home, project)
      assert_equal 6, checked.status.exitstatus
      assert_equal "trust_mismatch", payload.fetch("status")
      assert_equal "binding_mismatch", payload.fetch("reason")
      assert_equal original_binding, binding.read

      checker_cannot_replace, = invoke(CHECK, home, project, "--replace")
      assert_equal 64, checker_cannot_replace.status.exitstatus
      assert_equal original_binding, binding.read

      refused, = invoke(TRUST, home, project)
      assert_equal 6, refused.status.exitstatus
      assert_equal original_binding, binding.read

      replaced, replace_payload = invoke(TRUST, home, project, "--replace")
      assert replaced.success?, replaced.stderr
      assert_equal "replaced", replace_payload.fetch("action")
      refute_equal original_binding, binding.read
      assert invoke(CHECK, home, project).first.success?
    end
  end

  def test_http_is_limited_to_literal_loopback_hosts
    with_isolated_home do |home|
      allowed = [
        "http://localhost:3100",
        "http://127.0.0.42:3100",
        "http://[::1]:3100"
      ]
      allowed.each_with_index do |host, index|
        project = home.join("allowed-#{index}")
        write_manifest(project, host:, api_base: "#{host}/railspress/api/v1", token_file: "$HOME/.railspress/tokens/allowed-#{index}")
        assert invoke(TRUST, home, project).first.success?, host
      end

      ["http://example.test", "http://192.168.1.10", "http://localhost.example.test"].each_with_index do |host, index|
        project = home.join("rejected-#{index}")
        write_manifest(project, host:, api_base: "#{host}/railspress/api/v1", token_file: "$HOME/.railspress/tokens/rejected-#{index}")
        result, payload = invoke(CHECK, home, project)
        assert_equal 2, result.status.exitstatus
        assert_equal "invalid", payload.fetch("status")
        assert payload.fetch("errors").any? { |error| error.include?("HTTPS") }
      end
    end
  end

  def test_token_path_rejects_symlinked_root_and_descendant_parents
    with_isolated_home do |home|
      outside = home.join("outside")
      outside.mkpath
      railspress = home.join(".railspress")
      railspress.mkpath
      railspress.join("tokens").make_symlink(outside)
      project = home.join("root-link-project")
      write_manifest(project, token_file: "$HOME/.railspress/tokens/site")

      result, payload = invoke(CHECK, home, project)
      assert_equal 2, result.status.exitstatus
      assert payload.fetch("errors").any? { |error| error.include?("symlink") || error.include?("resolve") }

      railspress.join("tokens").unlink
      token_root = railspress.join("tokens")
      token_root.mkpath
      token_root.join("escape").make_symlink(outside)
      project = home.join("parent-link-project")
      write_manifest(project, token_file: "$HOME/.railspress/tokens/escape/site")

      result, payload = invoke(CHECK, home, project)
      assert_equal 2, result.status.exitstatus
      assert payload.fetch("errors").any? { |error| error.include?("symlink") || error.include?("resolve") }
    end
  end

  def test_home_must_be_absolute_and_existing
    with_isolated_home do |home|
      project = home.join("project")
      write_manifest(project)

      relative, payload = invoke(CHECK, home, project, env: { "HOME" => "relative-home" })
      assert_equal 2, relative.status.exitstatus
      assert_equal "invalid", payload.fetch("status")

      missing_home = home.join("missing-home")
      missing, payload = invoke(CHECK, home, project, env: { "HOME" => missing_home.to_s })
      assert_equal 2, missing.status.exitstatus
      assert_equal "invalid", payload.fetch("status")
    end
  end

  def test_checker_never_reads_the_token_file
    with_isolated_home do |home|
      project = home.join("project")
      token_path = home.join(".railspress", "tokens", "site")
      write_manifest(project)
      assert invoke(TRUST, home, project).first.success?
      token_path.dirname.mkpath
      token_path.write("unreadable credential material\n")
      token_path.chmod(0o000)

      result, payload = invoke(CHECK, home, project)
      assert result.success?, result.stderr
      assert_equal "ok", payload.fetch("status")
      assert_no_secret_output result
    ensure
      token_path.chmod(0o600) if token_path&.exist?
    end
  end

  def test_checker_rejects_insecure_or_symlinked_binding_files
    with_isolated_home do |home|
      project = home.join("project")
      write_manifest(project)
      trusted, payload = invoke(TRUST, home, project)
      assert trusted.success?, trusted.stderr
      binding = Pathname(payload.fetch("binding_path"))

      binding.chmod(0o644)
      checked, checked_payload = invoke(CHECK, home, project)
      assert_equal 2, checked.status.exitstatus
      assert checked_payload.fetch("errors").any? { |error| error.include?("owner-only") }

      binding.unlink
      outside = home.join("outside-binding")
      outside.write("{}\n")
      binding.make_symlink(outside)
      checked, checked_payload = invoke(CHECK, home, project)
      assert_equal 2, checked.status.exitstatus
      assert checked_payload.fetch("errors").any? { |error| error.include?("non-symlink") }
      assert_equal "{}\n", outside.read
    end
  end

  def test_symlinked_railspress_ancestor_cannot_supply_a_planted_binding
    with_isolated_home do |home|
      project = home.join("project")
      write_manifest(project)
      outside = home.join("outside-trust-storage")
      outside.join("bindings").mkpath
      home.join(".railspress").make_symlink(outside)

      canonical_token = outside.join("tokens", "blog.example.test").to_s
      binding = outside.join("bindings", "#{Digest::SHA256.hexdigest(canonical_token)}.json")
      planted = JSON.generate(
        "host" => "https://blog.example.test",
        "api_base" => "https://blog.example.test/railspress/api/v1",
        "token_path" => canonical_token
      ) + "\n"
      binding.write(planted)
      binding.chmod(0o600)

      checked, payload = invoke(CHECK, home, project)
      assert_equal 2, checked.status.exitstatus
      assert_equal "invalid", payload.fetch("status")
      assert payload.fetch("errors").any? { |error| error.include?("symlink") || error.include?("resolve") }
      assert_equal planted, binding.read
    end
  end

  def test_oversized_manifest_and_binding_are_rejected
    with_isolated_home do |home|
      project = home.join("oversized-manifest")
      manifest = write_manifest(project)
      manifest.write(manifest.read + ("x" * 1_048_576))
      checked, payload = invoke(CHECK, home, project)
      assert_equal 2, checked.status.exitstatus
      assert payload.fetch("errors").any? { |error| error.include?("safety limit") }

      project = home.join("oversized-binding")
      write_manifest(project, token_file: "$HOME/.railspress/tokens/oversized-binding")
      trusted, trust_payload = invoke(TRUST, home, project)
      assert trusted.success?, trusted.stderr
      binding = Pathname(trust_payload.fetch("binding_path"))
      binding.write("{" + (" " * 16_384) + "}")
      binding.chmod(0o600)

      checked, payload = invoke(CHECK, home, project)
      assert_equal 2, checked.status.exitstatus
      assert payload.fetch("errors").any? { |error| error.include?("safety limit") }
    end
  end
end
