# frozen_string_literal: true

require_relative "test_helper"
require "fileutils"
require "rbconfig"
require "stringio"
require_relative "../lib/railspress_agent"

class LifecycleTest < Minitest::Test
  def with_lifecycle
    with_isolated_home do |home|
      environment = sanitized_environment(home:)
      output = StringIO.new
      paths = RailspressAgent::Paths.new(environment:)
      lifecycle = RailspressAgent::Lifecycle.new(paths:, environment:, output:)
      yield home, paths, lifecycle, output
    end
  end

  def build_archive(directory, version)
    source = Pathname(directory).join("source-#{version}")
    source.mkpath
    %w[LICENSE bin lib scripts adapters docs templates].each do |entry|
      FileUtils.cp_r(ROOT.join(entry), source.join(entry))
    end
    source.join("VERSION").write("#{version}\n")
    version_source = source.join("lib/railspress_agent/version.rb")
    version_source.write(version_source.read.sub(/VERSION = "[^"]+"/, %(VERSION = "#{version}")))
    output = Pathname(directory).join("dist-#{version}")
    RailspressAgent::Archive.build(
      source_root: source,
      output_directory: output,
      version:,
      commit: "a" * 40
    )
  end

  def test_release_install_uses_stable_links_is_idempotent_and_preserves_user_data
    with_lifecycle do |home, paths, lifecycle, _output|
      release = build_archive(home, "0.1.0")
      tokens = home.join(".railspress/tokens/site.example.test")
      bindings = home.join(".railspress/bindings/site.example.test.json")
      tokens.dirname.mkpath
      bindings.dirname.mkpath
      File.chmod(0o700, home.join(".railspress"))
      tokens.write("secret sentinel\n")
      bindings.write("binding sentinel\n")

      lifecycle.install_archive(
        archive: release.fetch(:archive), version: "0.1.0",
        sha256: release.fetch(:sha256), selection: "all"
      )

      assert_equal "versions/0.1.0", File.readlink(paths.current)
      assert_equal "../agent/current/bin/railspress-agent", File.readlink(paths.shim)
      %w[codex claude].each do |runtime|
        target = paths.adapter_target(runtime)
        assert File.symlink?(target)
        assert_equal paths.release_adapter_source(runtime), File.readlink(target)
      end
      assert_equal "0.1.0", lifecycle.doctor.fetch("active")

      lifecycle.uninstall("claude")
      refute File.symlink?(paths.adapter_target("claude"))
      refute_includes JSON.parse(File.read(paths.install_metadata)).fetch("adapters"), "claude"
      lifecycle.install_adapters("claude")

      lifecycle.install_archive(
        archive: release.fetch(:archive), version: "0.1.0",
        sha256: release.fetch(:sha256), selection: "all"
      )
      lifecycle.uninstall

      refute File.exist?(paths.current)
      refute File.exist?(paths.shim)
      assert_equal "secret sentinel\n", tokens.read
      assert_equal "binding sentinel\n", bindings.read
    end
  end

  def test_update_and_offline_rollback_switch_atomic_pointers
    with_lifecycle do |home, paths, lifecycle, _output|
      first = build_archive(home, "0.1.0")
      second = build_archive(home, "0.1.1")
      lifecycle.install_archive(archive: first.fetch(:archive), version: "0.1.0", sha256: first.fetch(:sha256), selection: [])
      lifecycle.install_archive(archive: second.fetch(:archive), version: "0.1.1", sha256: second.fetch(:sha256), selection: [])

      assert_equal "0.1.1", lifecycle.active_version
      assert_equal "0.1.0", lifecycle.previous_version
      lifecycle.rollback
      assert_equal "0.1.0", lifecycle.active_version
      assert_equal "0.1.1", lifecycle.previous_version
      assert_equal %w[0.1.0 0.1.1], JSON.parse(File.read(paths.install_metadata)).fetch("versions")
    end
  end

  def test_dry_run_validates_without_creating_managed_state
    with_lifecycle do |home, paths, lifecycle, _output|
      release = build_archive(home, "0.1.0")
      result = lifecycle.install_archive(
        archive: release.fetch(:archive), version: "0.1.0",
        sha256: release.fetch(:sha256), selection: [], dry_run: true
      )

      assert result.fetch(:dry_run)
      refute File.exist?(paths.agent_root)
      refute File.exist?(paths.bin_root)
    end
  end

  def test_source_install_conflict_does_not_replace_existing_links
    with_lifecycle do |_home, paths, lifecycle, _output|
      lifecycle.install_source("codex", checkout: ROOT)
      original = File.readlink(paths.adapter_target("codex"))
      error = assert_raises(RailspressAgent::ConflictError) do
        Dir.mktmpdir("other-source-") do |checkout|
          FileUtils.cp_r(ROOT.join("bin"), checkout)
          FileUtils.cp_r(ROOT.join("adapters"), checkout)
          FileUtils.cp(ROOT.join("AGENTS.md"), checkout)
          lifecycle.install_source("codex", checkout:)
        end
      end

      assert_equal "source_conflict", error.code
      assert_equal original, File.readlink(paths.adapter_target("codex"))
    end
  end

  def test_checksum_failure_leaves_active_release_unchanged
    with_lifecycle do |home, _paths, lifecycle, _output|
      release = build_archive(home, "0.1.0")
      lifecycle.install_archive(archive: release.fetch(:archive), version: "0.1.0", sha256: release.fetch(:sha256), selection: [])

      error = assert_raises(RailspressAgent::InvalidReleaseError) do
        lifecycle.install_archive(archive: release.fetch(:archive), version: "0.1.0", sha256: "0" * 64, selection: [])
      end
      assert_equal "checksum_mismatch", error.code
      assert_equal "0.1.0", lifecycle.active_version
    end
  end

  def test_source_install_migrates_only_after_core_only_release_install
    with_lifecycle do |home, paths, lifecycle, _output|
      lifecycle.install_source("codex", checkout: ROOT)
      source_link = File.readlink(paths.adapter_target("codex"))
      release = build_archive(home, "0.1.0")

      lifecycle.install_archive(
        archive: release.fetch(:archive), version: "0.1.0",
        sha256: release.fetch(:sha256), selection: []
      )
      assert_equal source_link, File.readlink(paths.adapter_target("codex"))
      assert File.exist?(paths.source_metadata)

      lifecycle.migrate_source("codex")
      assert_equal paths.release_adapter_source("codex"), File.readlink(paths.adapter_target("codex"))
      assert_equal "../agent/current/bin/railspress-agent", File.readlink(paths.shim)
      refute File.exist?(paths.source_metadata)
      assert_equal "ok", lifecycle.doctor.fetch("status")
    end
  end

  def test_runtime_home_must_be_absolute_and_skills_directory_cannot_be_a_symlink
    with_isolated_home do |home|
      relative = sanitized_environment(home:, extra: { "CODEX_HOME" => "relative/codex" })
      paths = RailspressAgent::Paths.new(environment: relative)
      assert_raises(RailspressAgent::UnsafePathError) { paths.adapter_target("codex", environment: relative) }

      codex = home.join(".codex")
      external = home.join("external-skills")
      codex.mkpath
      external.mkpath
      File.symlink(external, codex.join("skills"))
      environment = sanitized_environment(home:)
      paths = RailspressAgent::Paths.new(environment:)
      assert_raises(RailspressAgent::UnsafePathError) { paths.adapter_target("codex", environment:) }
      assert_empty external.children

      codex.join("skills").unlink
      codex.join("skills").mkpath
      File.chmod(0o777, codex.join("skills"))
      assert_raises(RailspressAgent::UnsafePathError) { paths.adapter_target("codex", environment:) }

      unsafe_parent = home.join("shared-runtime")
      unsafe_parent.mkpath
      File.chmod(0o777, unsafe_parent)
      missing_home_environment = sanitized_environment(home:, extra: {
        "CODEX_HOME" => unsafe_parent.join("missing-codex")
      })
      unsafe_paths = RailspressAgent::Paths.new(environment: missing_home_environment)
      assert_raises(RailspressAgent::UnsafePathError) do
        unsafe_paths.adapter_target("codex", environment: missing_home_environment)
      end
      refute unsafe_parent.join("missing-codex").exist?
    end
  end

  def test_source_install_rolls_back_new_links_when_metadata_write_fails
    with_lifecycle do |_home, paths, lifecycle, _output|
      original_write = RailspressAgent::Metadata.method(:write)
      failing_write = lambda do |path, payload|
        raise Errno::EACCES, path if path == paths.source_metadata

        original_write.call(path, payload)
      end

      RailspressAgent::Metadata.stub(:write, failing_write) do
        assert_raises(Errno::EACCES) { lifecycle.install_source("codex", checkout: ROOT) }
      end

      refute File.exist?(paths.source_metadata)
      refute File.symlink?(paths.shim)
      refute File.symlink?(paths.adapter_target("codex"))
      assert File.file?(paths.lock_file)
    end
  end

  def test_source_install_rolls_back_first_adapter_when_second_creation_fails
    with_isolated_home do |home|
      environment = sanitized_environment(home:)
      paths = RailspressAgent::Paths.new(environment:)
      paths.define_singleton_method(:ensure_adapter_parent!) do |runtime, environment:|
        raise RailspressAgent::UnsafePathError.new("simulated second adapter failure", exit_status: 3, code: "unsafe_runtime_home") if runtime == "claude"

        super(runtime, environment:)
      end
      lifecycle = RailspressAgent::Lifecycle.new(paths:, environment:, output: StringIO.new)

      assert_raises(RailspressAgent::UnsafePathError) { lifecycle.install_source("all", checkout: ROOT) }
      refute File.symlink?(paths.adapter_target("codex", environment:))
      refute File.symlink?(paths.adapter_target("claude", environment:))
      refute File.symlink?(paths.shim)
      refute File.exist?(paths.source_metadata)
    end
  end

  def test_source_install_removes_adapter_when_success_output_fails
    with_isolated_home do |home|
      environment = sanitized_environment(home:)
      paths = RailspressAgent::Paths.new(environment:)
      failing_output = Object.new
      failing_output.define_singleton_method(:puts) { |_message| raise Errno::EPIPE }
      lifecycle = RailspressAgent::Lifecycle.new(paths:, environment:, output: failing_output)

      assert_raises(RailspressAgent::ConflictError) { lifecycle.install_source("codex", checkout: ROOT) }
      refute File.symlink?(paths.adapter_target("codex", environment:))
      refute File.symlink?(paths.shim)
      refute File.exist?(paths.source_metadata)
    end
  end

  def test_uninstall_preflights_all_versions_before_removing_active_links
    with_lifecycle do |home, paths, lifecycle, _output|
      release = build_archive(home, "0.1.0")
      lifecycle.install_archive(archive: release.fetch(:archive), version: "0.1.0", sha256: release.fetch(:sha256), selection: "codex")
      File.open(File.join(paths.installed_version_path("0.1.0"), "VERSION"), "ab") { |file| file.write("corrupt") }

      assert_raises(RailspressAgent::InvalidReleaseError) { lifecycle.uninstall }
      assert File.symlink?(paths.current)
      assert File.symlink?(paths.shim)
      assert File.symlink?(paths.adapter_target("codex"))
      assert File.exist?(paths.install_metadata)
    end
  end

  def test_install_preserves_an_unknown_current_target
    with_lifecycle do |home, paths, lifecycle, _output|
      release = build_archive(home, "0.1.0")
      Pathname(paths.agent_root).mkpath
      File.chmod(0o700, paths.railspress_root)
      File.chmod(0o700, paths.agent_root)
      File.write(paths.current, "foreign sentinel\n")

      assert_raises(RailspressAgent::ConflictError) do
        lifecycle.install_archive(archive: release.fetch(:archive), version: "0.1.0", sha256: release.fetch(:sha256), selection: [])
      end
      assert_equal "foreign sentinel\n", File.read(paths.current)
      refute File.exist?(paths.installed_version_path("0.1.0"))
    end
  end

  def test_concurrent_identical_release_installs_converge
    with_isolated_home do |home|
      release = build_archive(home, "0.1.0")
      command = [
        RbConfig.ruby, ROOT.join("bin/railspress-agent"), "internal-install-archive",
        release.fetch(:archive), "--version", "0.1.0", "--sha256", release.fetch(:sha256),
        "--adapters", "none"
      ]
      results = 2.times.map do
        Thread.new { run_command(*command, home:) }
      end.map(&:value)

      results.each { |result| assert result.success?, result.stderr }
      paths = RailspressAgent::Paths.new(environment: sanitized_environment(home:))
      assert_equal "versions/0.1.0", File.readlink(paths.current)
      assert_equal "0.1.0", JSON.parse(File.read(paths.install_metadata)).fetch("active")
      RailspressAgent::Archive.validate_extracted(paths.installed_version_path("0.1.0"), expected_version: "0.1.0")
    end
  end

  def test_rollback_rejects_a_corrupt_installed_target_without_switching
    with_lifecycle do |home, paths, lifecycle, _output|
      first = build_archive(home, "0.1.0")
      second = build_archive(home, "0.1.1")
      lifecycle.install_archive(archive: first.fetch(:archive), version: "0.1.0", sha256: first.fetch(:sha256), selection: [])
      lifecycle.install_archive(archive: second.fetch(:archive), version: "0.1.1", sha256: second.fetch(:sha256), selection: [])
      File.open(File.join(paths.installed_version_path("0.1.0"), "VERSION"), "ab") { |file| file.write("corrupt") }

      assert_raises(RailspressAgent::InvalidReleaseError) { lifecycle.rollback }
      assert_equal "0.1.1", lifecycle.active_version
      assert_equal "versions/0.1.1", File.readlink(paths.current)
    end
  end

  def test_concurrent_different_release_installs_leave_two_complete_versions
    with_isolated_home do |home|
      releases = %w[0.1.0 0.1.1].map { |version| [version, build_archive(home, version)] }
      results = releases.map do |version, release|
        Thread.new do
          run_command(
            RbConfig.ruby, ROOT.join("bin/railspress-agent"), "internal-install-archive",
            release.fetch(:archive), "--version", version, "--sha256", release.fetch(:sha256),
            "--adapters", "none", home:
          )
        end
      end.map(&:value)

      results.each { |result| assert result.success?, result.stderr }
      paths = RailspressAgent::Paths.new(environment: sanitized_environment(home:))
      state = JSON.parse(File.read(paths.install_metadata))
      assert_equal %w[0.1.0 0.1.1], state.fetch("versions")
      assert_includes %w[0.1.0 0.1.1], state.fetch("active")
      assert_includes %w[0.1.0 0.1.1], state.fetch("previous")
      refute_equal state.fetch("active"), state.fetch("previous")
      state.fetch("versions").each do |version|
        RailspressAgent::Archive.validate_extracted(paths.installed_version_path(version), expected_version: version)
      end
    end
  end

  def test_source_install_supports_a_checkout_path_with_spaces
    with_lifecycle do |home, paths, lifecycle, _output|
      checkout = home.join("source checkout")
      checkout.mkpath
      FileUtils.cp(ROOT.join("AGENTS.md"), checkout)
      FileUtils.cp_r(ROOT.join("bin"), checkout)
      FileUtils.cp_r(ROOT.join("adapters"), checkout)

      lifecycle.install_source("codex", checkout:)
      assert_equal checkout.realpath.to_s, JSON.parse(File.read(paths.source_metadata)).fetch("source")
      assert_equal checkout.join("adapters/codex/railspress").realpath.to_s,
        File.readlink(paths.adapter_target("codex"))
    end
  end

  def test_packaged_compatibility_wrapper_installs_a_release_adapter
    with_lifecycle do |home, paths, lifecycle, _output|
      release = build_archive(home, "0.1.0")
      lifecycle.install_archive(archive: release.fetch(:archive), version: "0.1.0", sha256: release.fetch(:sha256), selection: [])

      result = run_command(
        "sh", File.join(paths.current, "scripts/install-codex"), home:,
        env: { "PATH" => "#{File.dirname(RbConfig.ruby)}:#{ENV.fetch("PATH")}" }
      )
      assert result.success?, result.stderr
      assert_equal paths.release_adapter_source("codex"), File.readlink(paths.adapter_target("codex"))
      assert_includes JSON.parse(File.read(paths.install_metadata)).fetch("adapters"), "codex"
    end
  end

  def test_release_update_and_adapter_install_share_one_lifecycle_lock
    with_isolated_home do |home|
      first = build_archive(home, "0.1.0")
      second = build_archive(home, "0.1.1")
      paths = RailspressAgent::Paths.new(environment: sanitized_environment(home:))
      lifecycle = RailspressAgent::Lifecycle.new(paths:, environment: sanitized_environment(home:), output: StringIO.new)
      lifecycle.install_archive(archive: first.fetch(:archive), version: "0.1.0", sha256: first.fetch(:sha256), selection: [])

      ruby_path = RbConfig.ruby
      update_command = [
        ruby_path, ROOT.join("bin/railspress-agent"), "internal-install-archive", second.fetch(:archive),
        "--version", "0.1.1", "--sha256", second.fetch(:sha256), "--adapters", "none"
      ]
      adapter_command = [ruby_path, paths.shim, "install", "codex"]
      results = [update_command, adapter_command].map do |command|
        Thread.new { run_command(*command, home:) }
      end.map(&:value)

      results.each { |result| assert result.success?, result.stderr }
      state = JSON.parse(File.read(paths.install_metadata))
      assert_equal "0.1.1", state.fetch("active")
      assert_includes state.fetch("adapters"), "codex"
      assert_equal paths.release_adapter_source("codex"), File.readlink(paths.adapter_target("codex"))
      assert_equal "versions/0.1.1", File.readlink(paths.current)
    end
  end

  def test_release_update_and_uninstall_converge_to_a_complete_state
    with_isolated_home do |home|
      first = build_archive(home, "0.1.0")
      second = build_archive(home, "0.1.1")
      paths = RailspressAgent::Paths.new(environment: sanitized_environment(home:))
      lifecycle = RailspressAgent::Lifecycle.new(paths:, environment: sanitized_environment(home:), output: StringIO.new)
      lifecycle.install_archive(archive: first.fetch(:archive), version: "0.1.0", sha256: first.fetch(:sha256), selection: [])

      update_command = [
        RbConfig.ruby, ROOT.join("bin/railspress-agent"), "internal-install-archive", second.fetch(:archive),
        "--version", "0.1.1", "--sha256", second.fetch(:sha256), "--adapters", "none"
      ]
      uninstall_command = [RbConfig.ruby, paths.shim, "uninstall"]
      results = [update_command, uninstall_command].map do |command|
        Thread.new { run_command(*command, home:) }
      end.map(&:value)

      results.each { |result| assert result.success?, result.stderr }
      if File.exist?(paths.install_metadata)
        state = JSON.parse(File.read(paths.install_metadata))
        assert_equal state.fetch("active"), lifecycle.active_version
        RailspressAgent::Archive.validate_extracted(
          paths.installed_version_path(state.fetch("active")), expected_version: state.fetch("active")
        )
        assert File.symlink?(paths.shim)
      else
        refute File.exist?(paths.agent_root)
        refute File.symlink?(paths.shim)
      end
      assert File.file?(paths.lock_file)
    end
  end
end
