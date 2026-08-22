# frozen_string_literal: true

require_relative "test_helper"

class RepositoryHygieneTest < Minitest::Test
  TEXT_EXTENSIONS = %w[.md .rb .sh .yml .yaml .json].freeze

  def repository_files
    output, status = Open3.capture2("git", "ls-files", "--cached", "--others", "--exclude-standard", chdir: ROOT.to_s)
    assert status.success?
    output.lines.map(&:strip).reject(&:empty?).map { |entry| ROOT.join(entry) }.select(&:file?)
  end

  def test_required_scripts_are_executable_and_shell_syntax_is_valid
    scripts = %w[
      install-all install-codex install-claude store-token check-project-config
      trust-project-config
    ].map { |name| ROOT.join("scripts", name) }
    scripts.concat([
      ROOT.join("install.sh"),
      ROOT.join("bin", "railspress-agent"),
      ROOT.join("scripts", "build-release"),
      ROOT.join("scripts", "check-public-installer"),
      ROOT.join("scripts", "stage-domain-installer")
    ])

    scripts.each do |script|
      assert script.exist?, "missing required script #{script.relative_path_from(ROOT)}"
      assert script.executable?, "#{script.relative_path_from(ROOT)} must be executable"
    end

    ROOT.join("scripts").glob("install-*").select { |script| script.open(&:readline).include?("sh") }.each do |script|
      Dir.mktmpdir("railspress-shellcheck-") do |home|
        result = run_command("sh", "-n", script, home:)
        assert result.success?, "shell syntax error in #{script.relative_path_from(ROOT)}: #{result.stderr}"
      end
    end
    Dir.mktmpdir("railspress-shell-syntax-") do |home|
      result = run_command("sh", "-n", ROOT.join("install.sh"), home:)
      assert result.success?, "shell syntax error in install.sh: #{result.stderr}"
    end
  end

  def test_repository_has_no_generated_or_credential_artifacts
    forbidden_names = [".DS_Store", ".railspress_token"]
    repository_files.each do |path|
      relative = path.relative_path_from(ROOT).to_s
      refute_includes forbidden_names, path.basename.to_s, "generated/credential artifact tracked at #{relative}"
      refute_match(/(?:\.tmp|\.swp|~)\z/, path.basename.to_s, "temporary file tracked at #{relative}")
    end
  end

  def test_installable_guidance_does_not_reference_legacy_flat_credentials
    legacy = ["~", "/.railspress_token"].join
    installable = ROOT.glob("{README.md,AGENTS.md,adapters/**/*.md,docs/**/*.md,scripts/*}").select(&:file?)
    migration = ROOT.join("docs", "legacy-credential-migration.md")

    installable.each do |path|
      next if path == migration
      refute_includes path.read, legacy, "legacy credential path appears outside migration note: #{path.relative_path_from(ROOT)}"
    end
  end

  def test_repository_contains_no_literal_token_shaped_secrets
    repository_files.each do |path|
      text_file = TEXT_EXTENSIONS.include?(path.extname) ||
        %w[Gemfile Rakefile].include?(path.basename.to_s) ||
        path.dirname == ROOT.join("scripts")
      next unless text_file
      refute path.read.match?(TOKEN_PATTERN), "token-shaped secret found in #{path.relative_path_from(ROOT)}"
    end
  end

  def test_examples_use_only_placeholder_or_local_hosts
    installable = ROOT.glob("{README.md,AGENTS.md,adapters/**/*.md,docs/**/*.md,templates/**/*.md}").select(&:file?)
    host_pattern = %r{https?://([a-z0-9.-]+)(?::\d+)?}i

    installable.each do |path|
      path.read.scan(host_pattern).flatten.each do |host|
        distribution_hosts = %w[agent.railspress.org github.com]
        allowed = distribution_hosts.include?(host) || host == "localhost" || host.end_with?(".test", ".example", ".invalid", "example.com", "example.org")
        assert allowed, "non-placeholder host #{host} in #{path.relative_path_from(ROOT)}"
      end
    end
  end
end
