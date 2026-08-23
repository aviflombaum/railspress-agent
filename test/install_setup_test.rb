# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/railspress_agent"
require "stringio"

class InstallSetupTest < Minitest::Test
  class FakeTerminal
    attr_reader :output

    def initialize(input)
      @input = StringIO.new(input)
      @output = StringIO.new
    end

    def write(value) = @output.write(value)
    def flush = nil
    def gets(limit = nil) = limit ? @input.gets(limit) : @input.gets
  end

  def test_explicit_permission_repair_changes_only_an_owned_directory
    with_setup do |setup, paths, _output|
      root = Pathname(paths.railspress_root)
      root.mkpath
      root.chmod(0o755)

      setup.prepare(fix_permissions: true)

      assert_mode 0o700, root
    end
  end

  def test_interactive_permission_repair_requires_affirmative_consent
    with_isolated_home do |home|
      root = home.join(".railspress")
      root.mkpath
      root.chmod(0o755)

      terminal = FakeTerminal.new("yes\n")
      setup, = build_setup(home, terminal:)
      setup.prepare(interactive: true)
      assert_mode 0o700, root
      assert_includes terminal.output.string, "stores credentials"

      root.chmod(0o755)
      terminal = FakeTerminal.new("no\n")
      setup, _paths = build_setup(home, terminal:)
      error = assert_raises(RailspressAgent::UnsafePathError) { setup.prepare(interactive: true) }
      assert_mode 0o755, root
      assert_includes error.message, "declined"

      terminal = FakeTerminal.new("")
      setup, = build_setup(home, terminal:)
      assert_raises(RailspressAgent::UnsafePathError) { setup.prepare(interactive: true) }
      assert_mode 0o755, root
    end
  end

  def test_automatic_mode_prompts_when_a_terminal_is_available
    with_isolated_home do |home|
      root = home.join(".railspress")
      root.mkpath
      root.chmod(0o755)
      terminal = FakeTerminal.new("yes\nyes\n")
      setup, paths = build_setup(
        home, terminal:, path_active: false,
        extra_environment: {"CI" => "false"}
      )

      action = setup.prepare
      setup.finish(action)

      assert_mode 0o700, root
      assert_includes terminal.output.string, "Change permissions to 0700?"
      assert_includes terminal.output.string, "is not on PATH"
      assert_includes home.join(".zshrc").read, RailspressAgent::InstallSetup::PATH_MARKER
      refute setup.send(:path_active?)
      assert_equal Pathname(paths.home).join(".zshrc").to_s, action.profile
    end
  end

  def test_automatic_mode_is_non_interactive_in_ci_even_with_a_terminal
    with_isolated_home do |home|
      root = home.join(".railspress")
      root.mkpath
      root.chmod(0o755)
      terminal = FakeTerminal.new("yes\nyes\n")
      setup, = build_setup(
        home, terminal:, path_active: false,
        extra_environment: {"CI" => "true"}
      )

      action = setup.prepare
      setup.finish(action)

      assert_mode 0o755, root
      assert_empty terminal.output.string
      refute home.join(".zshrc").exist?
    end
  end

  def test_explicit_non_interactive_mode_overrides_an_available_terminal
    terminal = FakeTerminal.new("yes\n")
    with_setup(terminal:, path_active: false) do |setup, paths, _output|
      action = setup.prepare(interactive: false)
      setup.finish(action)

      assert_nil action.profile
      assert_empty terminal.output.string
      refute Pathname(paths.home).join(".zshrc").exist?
    end
  end

  def test_interactive_repair_requires_a_terminal_when_a_question_is_needed
    with_isolated_home do |home|
      root = home.join(".railspress")
      root.mkpath
      root.chmod(0o755)
      setup, = build_setup(home, terminal: false)

      error = assert_raises(RailspressAgent::UsageError) { setup.prepare(interactive: true) }

      assert_equal "no_terminal", error.code
      assert_mode 0o755, root
    end
  end

  def test_permission_repair_never_follows_a_symlink
    with_isolated_home do |home|
      outside = home.join("outside")
      outside.mkpath
      outside.chmod(0o755)
      home.join(".railspress").make_symlink(outside)
      setup, paths = build_setup(home)

      setup.prepare(fix_permissions: true)

      assert_mode 0o755, outside
      assert_raises(RailspressAgent::UnsafePathError) { paths.ensure_source_directories! }
    end
  end

  def test_add_to_path_detects_zsh_profile_and_is_idempotent
    with_setup(shell: "/bin/zsh") do |setup, paths, _output|
      action = setup.prepare(add_to_path: true)
      setup.finish(action)
      setup.finish(setup.prepare(add_to_path: true))

      profile = Pathname(paths.home).join(".zshrc")
      assert_equal 1, profile.read.scan(RailspressAgent::InstallSetup::PATH_MARKER).length
      assert_includes profile.read, 'export PATH="$HOME/.railspress/bin:$PATH"'
      assert_mode 0o600, profile
    end
  end

  def test_interactive_path_setup_can_be_declined
    terminal = FakeTerminal.new("n\n")
    with_setup(shell: "/bin/bash", terminal:) do |setup, paths, _output|
      action = setup.prepare(interactive: true)
      setup.finish(action)

      refute Pathname(paths.home).join(".bashrc").exist?
      assert_includes terminal.output.string, "Add it"
    end
  end

  def test_explicit_profile_must_be_safe_and_under_home
    with_setup do |setup, paths, _output|
      outside = File.join(File.dirname(paths.home), "outside-profile")
      error = assert_raises(RailspressAgent::UnsafePathError) do
        setup.prepare(add_to_path: true, profile: outside)
      end
      assert_equal "unsafe_profile", error.code

      target = Pathname(paths.home).join("real-profile")
      target.write("# profile\n")
      target.chmod(0o600)
      link = Pathname(paths.home).join("linked-profile")
      link.make_symlink(target)
      assert_raises(RailspressAgent::UnsafePathError) do
        setup.prepare(add_to_path: true, profile: link.to_s)
      end

      target.chmod(0o666)
      assert_raises(RailspressAgent::UnsafePathError) do
        setup.prepare(add_to_path: true, profile: target.to_s)
      end

      assert_raises(RailspressAgent::UnsafePathError) do
        setup.prepare(add_to_path: true, profile: "#{paths.home}/bad\nprofile")
      end
    ensure
      File.unlink(outside) if outside && File.exist?(outside)
    end
  end

  def test_profile_requires_add_to_path_and_unknown_shell_is_actionable
    with_setup(shell: "/bin/fish") do |setup, paths, _output|
      error = assert_raises(RailspressAgent::UsageError) do
        setup.prepare(profile: File.join(paths.home, ".profile"))
      end
      assert_match(/requires --add-to-path/, error.message)

      error = assert_raises(RailspressAgent::UsageError) { setup.prepare(add_to_path: true) }
      assert_equal "unknown_shell", error.code
      assert_match(/--profile/, error.message)
    end
  end

  def test_dry_run_reports_without_mutating_or_prompting
    with_isolated_home do |home|
      root = home.join(".railspress")
      root.mkpath
      root.chmod(0o755)
      setup, _paths, output = build_setup(home, shell: "/bin/zsh", terminal: false, path_active: false)

      action = setup.prepare(interactive: true, dry_run: true)
      setup.finish(action, dry_run: true)

      assert_mode 0o755, root
      refute home.join(".zshrc").exist?
      assert_includes output.string, "Would change"
      assert_includes output.string, "Would add"
    end
  end

  def test_existing_path_or_profile_entry_skips_setup
    with_setup(shell: "/bin/zsh", path_active: true, terminal: false) do |setup, paths, _output|
      action = setup.prepare(interactive: true)
      assert_nil action.profile
      refute Pathname(paths.home).join(".zshrc").exist?
    end

    with_setup(shell: "/bin/zsh", terminal: false) do |setup, paths, _output|
      profile = Pathname(paths.home).join(".zshrc")
      profile.write("export PATH=\"$HOME/.railspress/bin:$PATH\"\n")
      action = setup.prepare(interactive: true)
      assert_nil action.profile
      assert_equal 1, profile.read.lines.length
    end
  end

  private

  def with_setup(shell: "/bin/zsh", terminal: false, path_active: false)
    with_isolated_home do |home|
      setup, paths, output = build_setup(home, shell:, terminal:, path_active:)
      yield setup, paths, output
    end
  end

  def build_setup(home, shell: "/bin/zsh", terminal: false, path_active: true, extra_environment: {})
    paths = RailspressAgent::Paths.new(environment: sanitized_environment(home:))
    path = ENV.fetch("PATH")
    path = "#{paths.bin_root}#{File::PATH_SEPARATOR}#{path}" if path_active
    environment = sanitized_environment(
      home:, extra: {"SHELL" => shell, "PATH" => path}.merge(extra_environment)
    )
    output = StringIO.new
    setup = RailspressAgent::InstallSetup.new(paths:, environment:, output:, terminal:)
    [setup, paths, output]
  end
end
