# frozen_string_literal: true

require_relative "test_helper"
require "fileutils"
require "rbconfig"
require "shellwords"

$LOAD_PATH.unshift RailsPressTestSupport::ROOT.join("lib").to_s
require "railspress_agent"

class BootstrapInstallerTest < Minitest::Test
  SCRIPT = ROOT.join("install.sh").freeze
  VERSION = "1.2.3"

  def test_pinned_install_verifies_and_hands_off_to_selected_adapter
    with_bootstrap_fixture do |fixture|
      profile = fixture[:home].join(".zshrc")
      token = fixture[:home].join(".railspress", "tokens", "example.test")
      profile.write("# user profile\n")
      token.dirname.mkpath
      token.write("preserve-me\n")
      codex_home = fixture[:home].join("Codex Home")

      result = run_bootstrap(fixture, "--version", VERSION, "--codex", env: {
        "CODEX_HOME" => codex_home,
        "RAILSPRESS_TEST_SECRET" => "must-not-reach-handoff"
      })

      assert result.success?, result.stderr
      arguments = fixture[:handoff_log].read.lines.map(&:chomp)
      assert_equal "internal-install-archive", arguments[0]
      archive_argument = arguments[1]
      assert_equal ["--version", VERSION], arguments[2, 2]
      assert_equal "--sha256", arguments[4]
      assert_match(/\A[a-f0-9]{64}\z/, arguments[5])
      assert_equal ["--adapters", "codex"], arguments[6, 2]
      assert_includes arguments, "--non-interactive"
      refute File.exist?(archive_argument), "bootstrap temporary archive was not cleaned up"
      environment = fixture[:handoff_env].read
      assert_includes environment, "CODEX_HOME=#{codex_home}"
      refute_includes environment, "RAILSPRESS_TEST_SECRET"
      assert_equal "# user profile\n", profile.read
      assert_equal "preserve-me\n", token.read
      assert_empty fixture[:tmp].children
      assert_no_secret_output result
    end
  end

  def test_local_release_directory_installs_without_network_access
    with_bootstrap_fixture do |fixture|
      local_release = fixture[:root].join("local-release")
      local_release.mkpath
      FileUtils.cp(fixture[:archive], local_release.join("railspress-agent.tar.gz"))
      FileUtils.cp(fixture[:checksums], local_release.join("SHA256SUMS"))

      result = run_bootstrap(fixture, "--version", VERSION, "--all", env: {
        "RAILSPRESS_RELEASE_DIR" => local_release,
        "PATH" => without_executable(fixture, "curl")
      })

      assert result.success?, result.stderr
      refute fixture[:curl_log].exist?
      arguments = fixture[:handoff_log].read.lines.map(&:chomp)
      assert_equal ["--version", VERSION], arguments[2, 2]
      assert_equal ["--adapters", "all"], arguments[6, 2]
      refute_includes fixture[:handoff_env].read, "RAILSPRESS_RELEASE_DIR"
    end
  end

  def test_local_release_directory_requires_version_and_an_absolute_safe_directory
    with_bootstrap_fixture do |fixture|
      missing_version = run_bootstrap(fixture, env: {"RAILSPRESS_RELEASE_DIR" => fixture[:root]})
      refute missing_version.success?
      assert_match(/requires --version/i, missing_version.stderr)

      relative = run_bootstrap(fixture, "--version", VERSION, env: {"RAILSPRESS_RELEASE_DIR" => "dist"})
      refute relative.success?
      assert_match(/must be an absolute path/i, relative.stderr)
      refute fixture[:curl_log].exist?
    end
  end

  def test_local_release_directory_requires_both_owned_regular_assets
    with_bootstrap_fixture do |fixture|
      local_release = fixture[:root].join("incomplete-release")
      local_release.mkpath
      FileUtils.cp(fixture[:archive], local_release.join("railspress-agent.tar.gz"))

      result = run_bootstrap(fixture, "--version", VERSION, env: {
        "RAILSPRESS_RELEASE_DIR" => local_release
      })

      refute result.success?
      assert_match(/failed to copy local release assets/i, result.stderr)
      refute fixture[:curl_log].exist?
      refute fixture[:handoff_log].exist?
    end
  end

  def test_local_release_directory_rejects_a_writable_asset
    with_bootstrap_fixture do |fixture|
      local_release = fixture[:root].join("writable-release")
      local_release.mkpath
      archive = local_release.join("railspress-agent.tar.gz")
      FileUtils.cp(fixture[:archive], archive)
      FileUtils.cp(fixture[:checksums], local_release.join("SHA256SUMS"))
      archive.chmod(0o666)

      result = run_bootstrap(fixture, "--version", VERSION, env: {
        "RAILSPRESS_RELEASE_DIR" => local_release
      })

      refute result.success?
      assert_match(/must not be group- or world-writable/i, result.stderr)
      refute fixture[:handoff_log].exist?
    end
  end

  def test_latest_is_resolved_once_and_runtime_detection_can_select_claude
    with_bootstrap_fixture do |fixture|
      fixture[:home].join(".claude").mkpath

      result = run_bootstrap(fixture)

      assert result.success?, result.stderr
      arguments = fixture[:handoff_log].read.lines.map(&:chomp)
      assert_equal ["--adapters", "claude"], arguments[6, 2]
      requests = fixture[:curl_log].read.lines
      assert_equal 1, requests.count { |line| line.include?("/releases/latest") }
      assert requests.any? { |line| line.include?("/releases/download/v#{VERSION}/railspress-agent.tar.gz") }
      assert requests.any? { |line| line.include?("/releases/download/v#{VERSION}/SHA256SUMS") }
      archive_request = requests.find { |line| line.include?("/railspress-agent.tar.gz") }
      checksum_request = requests.find { |line| line.include?("/SHA256SUMS") }
      assert_includes archive_request, "--max-filesize 67108864"
      assert_includes checksum_request, "--max-filesize 1024"
      requests.each do |request|
        assert_includes request, "--proto =https"
        assert_includes request, "--proto-redir =https"
        assert_includes request, "--tlsv1.2"
        assert_includes request, "--max-redirs 4"
        assert_includes request, "--max-time 120"
        refute_includes request, "--location-trusted"
        refute_includes request, "--insecure"
      end
    end
  end

  def test_no_detected_runtime_installs_core_only_and_prints_follow_up
    with_bootstrap_fixture do |fixture|
      result = run_bootstrap(fixture, "--version", VERSION)

      assert result.success?, result.stderr
      arguments = fixture[:handoff_log].read.lines.map(&:chomp)
      assert_equal ["--adapters", "none"], arguments[6, 2]
      assert_includes result.stdout, "No Codex or Claude runtime was detected"
      assert_includes result.stdout, "install codex"
      assert_includes result.stdout, "no shell profile was modified"
    end
  end

  def test_all_and_dry_run_are_forwarded_without_durable_bootstrap_files
    with_bootstrap_fixture do |fixture|
      result = run_bootstrap(fixture, "--version", VERSION, "--all", "--dry-run")

      assert result.success?, result.stderr
      arguments = fixture[:handoff_log].read.lines.map(&:chomp)
      assert_equal ["--adapters", "all", "--dry-run"], arguments[6, 3]
      assert_includes result.stdout, "dry-run completed"
      assert_empty fixture[:tmp].children
      refute fixture[:home].join(".railspress", "agent").exist?
    end
  end

  def test_setup_options_and_shell_are_forwarded_to_the_verified_handoff
    with_bootstrap_fixture do |fixture|
      profile = fixture[:home].join(".zshrc")
      result = run_bootstrap(
        fixture,
        "--version", VERSION, "--all", "--interactive", "--fix-permissions",
        "--add-to-path", "--profile", profile,
        env: {"SHELL" => "/bin/zsh"}
      )

      assert result.success?, result.stderr
      arguments = fixture[:handoff_log].read.lines.map(&:chomp)
      assert_equal [
        "--adapters", "all", "--interactive", "--fix-permissions",
        "--add-to-path", "--profile", profile.to_s
      ], arguments[6, 7]
      environment = fixture[:handoff_env].read
      assert_includes environment, "SHELL=/bin/zsh"
      refute_includes environment, "RAILSPRESS_"
    end
  end

  def test_explicit_non_interactive_mode_is_forwarded
    with_bootstrap_fixture do |fixture|
      result = run_bootstrap(fixture, "--version", VERSION, "--non-interactive")

      assert result.success?, result.stderr
      arguments = fixture[:handoff_log].read.lines.map(&:chomp)
      assert_includes arguments, "--non-interactive"
      refute_includes arguments, "--interactive"
    end
  end

  def test_automatic_mode_uses_a_controlling_terminal_outside_ci
    with_bootstrap_fixture do |fixture|
      terminal_bin = write_terminal_detecting_ruby(fixture)
      result = run_bootstrap(fixture, "--version", VERSION, env: {
        "CI" => "false",
        "PATH" => "#{terminal_bin}:#{fixture[:bin]}:#{ENV.fetch('PATH')}"
      })

      assert result.success?, result.stderr
      arguments = fixture[:handoff_log].read.lines.map(&:chomp)
      assert_includes arguments, "--interactive"
      refute_includes arguments, "--non-interactive"
    end
  end

  def test_automatic_mode_stays_non_interactive_in_ci_with_a_terminal
    with_bootstrap_fixture do |fixture|
      terminal_bin = write_terminal_detecting_ruby(fixture)
      result = run_bootstrap(fixture, "--version", VERSION, env: {
        "CI" => "true",
        "PATH" => "#{terminal_bin}:#{fixture[:bin]}:#{ENV.fetch('PATH')}"
      })

      assert result.success?, result.stderr
      arguments = fixture[:handoff_log].read.lines.map(&:chomp)
      assert_includes arguments, "--non-interactive"
      refute_includes arguments, "--interactive"
    end
  end

  def test_interaction_modes_are_mutually_exclusive_before_download
    with_bootstrap_fixture do |fixture|
      result = run_bootstrap(
        fixture, "--version", VERSION, "--interactive", "--non-interactive"
      )

      refute result.success?
      assert_match(/only one interaction mode/i, result.stderr)
      refute fixture[:curl_log].exist?
    end
  end

  def test_profile_option_requires_a_value_before_download
    with_bootstrap_fixture do |fixture|
      result = run_bootstrap(fixture, "--version", VERSION, "--profile")

      refute result.success?
      assert_match(/--profile requires a value/i, result.stderr)
      refute fixture[:curl_log].exist?
    end
  end

  def test_no_adapters_explicitly_bypasses_runtime_detection
    with_bootstrap_fixture do |fixture|
      fixture[:home].join(".codex").mkpath
      fixture[:home].join(".claude").mkpath

      result = run_bootstrap(fixture, "--version", VERSION, "--no-adapters")

      assert result.success?, result.stderr
      arguments = fixture[:handoff_log].read.lines.map(&:chomp)
      assert_equal ["--adapters", "none"], arguments[6, 2]
      refute_includes result.stdout, "No Codex or Claude runtime was detected"
    end
  end

  def test_adapter_selectors_are_mutually_exclusive
    with_bootstrap_fixture do |fixture|
      result = run_bootstrap(fixture, "--version", VERSION, "--codex", "--no-adapters")

      refute result.success?
      assert_match(/only one adapter selector/i, result.stderr)
      refute fixture[:curl_log].exist?
    end
  end

  def test_relative_runtime_home_is_rejected_before_download
    with_bootstrap_fixture do |fixture|
      result = run_bootstrap(fixture, "--version", VERSION, "--codex", env: {"CODEX_HOME" => "relative"})

      refute result.success?
      assert_match(/CODEX_HOME must be an absolute path/i, result.stderr)
      refute fixture[:curl_log].exist?
    end
  end

  def test_checksum_mismatch_stops_before_archive_inspection_or_handoff
    with_bootstrap_fixture do |fixture|
      fixture[:archive].binwrite("not a gzip or tar archive")
      fixture[:checksums].write("#{'0' * 64}  railspress-agent.tar.gz\n")

      result = run_bootstrap(fixture, "--version", VERSION, "--codex")

      refute result.success?
      refute fixture[:handoff_log].exist?
      assert_match(/checksum/i, result.stderr)
      assert_empty fixture[:tmp].children
    end
  end

  def test_hostile_archive_member_is_rejected_before_handoff
    with_bootstrap_fixture do |fixture|
      write_hostile_archive(fixture[:archive])
      write_checksum(fixture[:archive], fixture[:checksums])

      result = run_bootstrap(fixture, "--version", VERSION, "--claude")

      refute result.success?
      refute fixture[:handoff_log].exist?
      assert_match(/archive member safety/i, result.stderr)
      assert_empty fixture[:tmp].children
    end
  end

  def test_latest_rejects_unexpected_or_prerelease_redirects
    with_bootstrap_fixture do |fixture|
      unexpected = run_bootstrap(fixture, env: {
        "FAKE_LATEST_EFFECTIVE" => "https://attacker.example/releases/tag/v#{VERSION}"
      })
      refute unexpected.success?
      assert_match(/unexpected URL/i, unexpected.stderr)

      prerelease = run_bootstrap(fixture, env: {
        "FAKE_LATEST_EFFECTIVE" => "https://github.com/aviflombaum/railspress-agent/releases/tag/v#{VERSION}-rc.1"
      })
      refute prerelease.success?
      assert_match(/stable semantic version/i, prerelease.stderr)
      refute fixture[:handoff_log].exist?
    end
  end

  def test_asset_http_downgrade_is_rejected
    with_bootstrap_fixture do |fixture|
      result = run_bootstrap(fixture, "--version", VERSION, env: {
        "FAKE_ASSET_EFFECTIVE" => "http://release-assets.githubusercontent.com/archive"
      })

      refute result.success?
      refute fixture[:handoff_log].exist?
      assert_match(/approved HTTPS GitHub hosts/i, result.stderr)
    end
  end

  def test_invalid_explicit_version_never_requests_latest_or_assets
    with_bootstrap_fixture do |fixture|
      result = run_bootstrap(fixture, "--version", "../latest", "--codex")

      refute result.success?
      assert_match(/invalid semantic version/i, result.stderr)
      requests = fixture[:curl_log].exist? ? fixture[:curl_log].read : ""
      refute_includes requests, "/releases/latest"
      refute_includes requests, "/releases/download/"
      refute fixture[:handoff_log].exist?
    end
  end

  def test_semver_numeric_prerelease_with_a_leading_zero_is_rejected
    with_bootstrap_fixture do |fixture|
      result = run_bootstrap(fixture, "--version", "1.2.3-01", "--codex")

      refute result.success?
      assert_match(/invalid semantic version/i, result.stderr)
      refute fixture[:curl_log].exist?
      refute fixture[:handoff_log].exist?
    end
  end

  def test_refuses_sudo_ambiguity_before_download
    with_bootstrap_fixture do |fixture|
      result = run_bootstrap(fixture, "--version", VERSION, env: {"SUDO_USER" => "root"})

      refute result.success?
      assert_match(/sudo environment/i, result.stderr)
      refute fixture[:curl_log].exist?
    end
  end

  def test_refuses_root_before_download
    with_bootstrap_fixture do |fixture|
      root_bin = fixture[:root].join("root-bin")
      root_bin.mkpath
      root_bin.join("id").write("#!/bin/sh\nprintf '0\\n'\n")
      root_bin.join("id").chmod(0o755)

      result = run_bootstrap(fixture, "--version", VERSION, env: {
        "PATH" => "#{root_bin}:#{fixture[:bin]}:#{ENV.fetch('PATH')}"
      })

      refute result.success?
      assert_match(/refusing to install as root/i, result.stderr)
      refute fixture[:curl_log].exist?
    end
  end

  def test_missing_ruby_fails_before_download
    with_bootstrap_fixture do |fixture|
      tools = fixture[:root].join("tools-without-ruby")
      tools.mkpath
      %w[id uname tar env].each do |name|
        File.symlink(find_executable(name), tools.join(name))
      end
      File.symlink(fixture[:bin].join("curl"), tools.join("curl"))

      result = run_bootstrap(fixture, "--version", VERSION, env: {"PATH" => tools.to_s})

      refute result.success?
      assert_match(/Ruby 3\.3\.0 or newer is required/i, result.stderr)
      refute fixture[:curl_log].exist?
    end
  end

  def test_old_ruby_fails_with_actionable_version_before_download
    with_bootstrap_fixture do |fixture|
      old_bin = fixture[:root].join("old-ruby-bin")
      old_bin.mkpath
      wrapper = old_bin.join("ruby")
      wrapper.write(<<~SH)
        #!/bin/sh
        case "$*" in
          *'parts.call(RUBY_VERSION)'*) exit 1 ;;
          *'print RUBY_VERSION'*) printf '3.2.9'; exit 0 ;;
        esac
        exec #{Shellwords.escape(RbConfig.ruby)} "$@"
      SH
      wrapper.chmod(0o755)

      result = run_bootstrap(fixture, "--version", VERSION, env: {
        "PATH" => "#{old_bin}:#{fixture[:bin]}:#{ENV.fetch('PATH')}"
      })

      refute result.success?
      assert_match(/Ruby 3\.3\.0 or newer is required \(found 3\.2\.9\)/i, result.stderr)
      refute fixture[:curl_log].exist?
    end
  end

  def test_old_curl_fails_before_download
    with_bootstrap_fixture do |fixture|
      result = run_bootstrap(fixture, "--version", VERSION, env: {"FAKE_CURL_VERSION" => "8.3.0"})

      refute result.success?
      assert_match(/curl 8\.4\.0 or newer is required/i, result.stderr)
      refute fixture[:curl_log].exist?
      refute fixture[:handoff_log].exist?
    end
  end

  def test_help_is_available_without_running_preflight
    Dir.mktmpdir("railspress-bootstrap-help-") do |directory|
      result = run_command("/bin/sh", SCRIPT, "--help", home: directory, env: {"PATH" => "/nonexistent"})

      assert result.success?, result.stderr
      assert_includes result.stdout, "Usage: install.sh"
    end
  end

  private

  def with_bootstrap_fixture
    with_isolated_home do |home|
      root = Pathname(Dir.mktmpdir("railspress-bootstrap-fixture-"))
      begin
        tmp = root.join("tmp")
        bin = root.join("bin")
        tmp.mkpath
        bin.mkpath
        handoff_log = root.join("handoff-arguments")
        handoff_env = root.join("handoff-environment")
        archive, checksums = build_fake_release(root, handoff_log, handoff_env)
        curl_log = root.join("curl-requests")
        write_fake_curl(bin.join("curl"))
        fixture = {
          root:, home:, tmp:, bin:, archive:, checksums:, curl_log:,
          handoff_log:, handoff_env:
        }
        yield fixture
      ensure
        FileUtils.remove_entry_secure(root) if root&.directory?
      end
    end
  end

  def build_fake_release(root, handoff_log, handoff_env)
    source = root.join("release-source")
    source.join("bin").mkpath
    source.join("VERSION").write("#{VERSION}\n")
    source.join("LICENSE").write("test release\n")
    entrypoint = source.join("bin", "railspress-agent")
    entrypoint.write(<<~RUBY)
      #!/usr/bin/env ruby
      File.write(#{handoff_log.to_s.inspect}, ARGV.join("\\n") + "\\n")
      File.write(#{handoff_env.to_s.inspect}, ENV.sort.map { |key, value| "\#{key}=\#{value}" }.join("\\n") + "\\n")
    RUBY
    entrypoint.chmod(0o755)
    output = root.join("release-assets")
    result = RailspressAgent::Archive.build(
      source_root: source,
      output_directory: output,
      version: VERSION,
      commit: "a" * 40
    )
    [Pathname(result.fetch(:archive)), Pathname(result.fetch(:checksums))]
  end

  def write_fake_curl(path)
    path.write(<<~'SH')
      #!/bin/sh
      if [ "${1-}" = "-q" ] && [ "${2-}" = "--version" ]; then
        printf 'curl %s (test) libcurl/%s\n' "${FAKE_CURL_VERSION:-8.7.1}" "${FAKE_CURL_VERSION:-8.7.1}"
        exit 0
      fi
      original_arguments=$*
      output=""
      url=""
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --output|--write-out|--max-redirs|--connect-timeout|--max-time|--retry|--retry-delay|--proto|--proto-redir|--max-filesize)
            if [ "$1" = "--output" ]; then output=$2; fi
            shift 2
            ;;
          --tlsv1.2|--fail|--silent|--show-error|--location|--head|-q)
            shift
            ;;
          *)
            url=$1
            shift
            ;;
        esac
      done
      printf '%s\n' "$original_arguments" >> "$FAKE_CURL_LOG"
      case "$url" in
        */releases/latest)
          printf '%s' "${FAKE_LATEST_EFFECTIVE:-https://github.com/aviflombaum/railspress-agent/releases/tag/v1.2.3}"
          ;;
        */railspress-agent.tar.gz)
          cp "$FAKE_ARCHIVE" "$output"
          printf '%s' "${FAKE_ASSET_EFFECTIVE:-$url}"
          ;;
        */SHA256SUMS)
          cp "$FAKE_CHECKSUMS" "$output"
          printf '%s' "${FAKE_ASSET_EFFECTIVE:-$url}"
          ;;
        *)
          printf 'unexpected fake curl URL: %s\n' "$url" >&2
          exit 22
          ;;
      esac
    SH
    path.chmod(0o755)
  end

  def write_terminal_detecting_ruby(fixture)
    directory = fixture[:root].join("terminal-ruby-bin")
    directory.mkpath
    wrapper = directory.join("ruby")
    wrapper.write(<<~SH)
      #!/bin/sh
      case "$*" in
        *'File.open("/dev/tty"'*) exit 0 ;;
      esac
      exec #{Shellwords.escape(RbConfig.ruby)} "$@"
    SH
    wrapper.chmod(0o755)
    directory
  end

  def run_bootstrap(fixture, *arguments, env: {})
    defaults = {
      "PATH" => "#{fixture[:bin]}:#{ENV.fetch('PATH')}",
      "TMPDIR" => fixture[:tmp],
      "FAKE_ARCHIVE" => fixture[:archive],
      "FAKE_CHECKSUMS" => fixture[:checksums],
      "FAKE_CURL_LOG" => fixture[:curl_log]
    }
    run_command("/bin/sh", SCRIPT, *arguments, home: fixture[:home], env: defaults.merge(env))
  end

  def write_hostile_archive(path)
    require "rubygems/package"
    Zlib::GzipWriter.open(path.to_s) do |gzip|
      Gem::Package::TarWriter.new(gzip) do |tar|
        content = "escape\n"
        tar.add_file_simple("../escape", 0o644, content.bytesize) { |io| io.write(content) }
      end
    end
  end

  def write_checksum(archive, checksums)
    checksums.write("#{Digest::SHA256.file(archive).hexdigest}  railspress-agent.tar.gz\n")
  end

  def find_executable(name)
    ENV.fetch("PATH").split(File::PATH_SEPARATOR).map { |directory| File.join(directory, name) }
      .find { |candidate| File.file?(candidate) && File.executable?(candidate) } || raise("missing test tool: #{name}")
  end

  def without_executable(fixture, excluded)
    tools = fixture[:root].join("tools-without-#{excluded}")
    tools.mkpath
    %w[id uname tar gzip ruby env sed mktemp rm mkdir wc tr].each do |name|
      next if name == excluded
      File.symlink(find_executable(name), tools.join(name))
    end
    tools.to_s
  end
end
