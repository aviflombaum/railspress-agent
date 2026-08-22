# frozen_string_literal: true

require "fileutils"
require "securerandom"

module RailspressAgent
  class AdapterInstaller
    LABELS = { "codex" => "Codex", "claude" => "Claude" }.freeze

    def initialize(paths, environment: ENV, output: $stdout)
      @paths = paths
      @environment = environment
      @output = output
    end

    def expand_selection(selection)
      if selection.is_a?(Array)
        invalid = selection - Distribution::RUNTIMES
        raise UsageError.new("unsupported agent runtime: #{invalid.first}", exit_status: 64, code: "unsupported_runtime") unless invalid.empty?
        return selection.uniq
      end
      return Distribution::RUNTIMES if selection == "all"
      return [selection] if Distribution::RUNTIMES.include?(selection)

      raise UsageError.new("expected codex, claude, or all", exit_status: 64, code: "unsupported_runtime")
    end

    def detected_runtimes
      Distribution::RUNTIMES.select do |runtime|
        variable = "#{runtime.upcase}_HOME"
        @environment.key?(variable) || File.directory?(@paths.runtime_home(runtime, environment: @environment))
      end
    end

    def preflight_release(selection)
      expand_selection(selection).each do |runtime|
        target = @paths.adapter_target(runtime, environment: @environment)
        expected = @paths.release_adapter_source(runtime)
        ensure_available!(runtime, target, expected)
      end
    end

    def install_release(selection, dry_run: false)
      created = []
      expand_selection(selection).each do |runtime|
        result = install_link(runtime, @paths.release_adapter_source(runtime), literal_source: true, dry_run:)
        created << runtime if result == :created
      end
      created
    rescue StandardError
      remove_created_release(created)
      raise
    end

    def install_source(selection, checkout, dry_run: false)
      source_root = File.realpath(checkout)
      unless File.file?(File.join(source_root, "AGENTS.md")) && File.file?(File.join(source_root, "bin", "railspress-agent"))
        raise ConflictError.new("not a RailsPress Agent source checkout: #{source_root}", exit_status: 5, code: "invalid_source")
      end
      sources = expand_selection(selection).to_h do |runtime|
        [runtime, File.realpath(File.join(source_root, "adapters", runtime, "railspress"))]
      end
      sources.each do |runtime, source|
        ensure_available!(runtime, @paths.adapter_target(runtime, environment: @environment), source, literal_source: false)
      end
      created = []
      sources.each do |runtime, source|
        result = install_link(runtime, source, literal_source: false, dry_run:)
        created << runtime if result == :created
      end
      created
    rescue StandardError
      remove_created_source(created || [], source_root) if defined?(source_root) && source_root
      raise
    rescue SystemCallError => error
      raise ConflictError.new("cannot inspect source checkout: #{error.message}", exit_status: 5, code: "invalid_source")
    end

    def install_release_adapters(selection, dry_run: false)
      created = install_release(selection, dry_run:)
      [targets(selection), created]
    end

    def migrate_source(selection, dry_run: false)
      runtimes = expand_selection(selection)
      runtimes.each do |runtime|
        target = @paths.adapter_target(runtime, environment: @environment)
        unless legacy_source_link?(runtime, target)
          raise ConflictError.new("adapter is not a recognized RailsPress source link: #{target}", exit_status: 5, code: "source_migration_conflict")
        end
      end
      originals = {}
      runtimes.each do |runtime|
        target = @paths.adapter_target(runtime, environment: @environment)
        expected = @paths.release_adapter_source(runtime)
        @output.puts "Would migrate RailsPress #{LABELS.fetch(runtime)} skill: #{target} -> #{expected}" if dry_run
        next if dry_run

        original = File.readlink(target)
        File.unlink(target)
        begin
          File.symlink(expected, target)
          originals[runtime] = original
        rescue SystemCallError
          File.symlink(original, target) unless File.exist?(target) || File.symlink?(target)
          raise
        end
        @output.puts "Migrated RailsPress #{LABELS.fetch(runtime)} skill: #{target} -> #{expected}"
      end
      originals
    rescue SystemCallError => error
      rollback_source_migration(originals || {})
      raise ConflictError.new("cannot migrate source adapter: #{error.message}", exit_status: 5, code: "source_migration_conflict")
    end

    def rollback_source_migration(originals)
      originals.each do |runtime, original|
        target = @paths.adapter_target(runtime, environment: @environment)
        expected = @paths.release_adapter_source(runtime)
        next unless exact_link?(target, expected, literal_source: true)

        File.unlink(target)
        File.symlink(original, target)
      end
    end

    def remove(selection, expected_mode:, dry_run: false)
      validate_removal(selection, expected_mode:).each do |runtime, target|
        @output.puts "Would remove RailsPress #{LABELS.fetch(runtime)} skill: #{target}" if dry_run
        File.unlink(target) unless dry_run
      end
    end

    def validate_removal(selection, expected_mode:)
      expand_selection(selection).filter_map do |runtime|
        target = @paths.adapter_target(runtime, environment: @environment)
        next unless File.exist?(target) || File.symlink?(target)

        expected = if expected_mode == "release"
          @paths.release_adapter_source(runtime)
        else
          source_metadata = Metadata.read(@paths.source_metadata, expected_mode: "source")
          File.join(source_metadata.fetch("source"), "adapters", runtime, "railspress")
        end
        unless exact_link?(target, expected, literal_source: expected_mode == "release")
          raise ConflictError.new("refusing to remove changed adapter target: #{target}", exit_status: 5, code: "adapter_conflict")
        end
        [runtime, target]
      end
    end

    def targets(selection)
      expand_selection(selection).to_h do |runtime|
        [runtime, @paths.adapter_target(runtime, environment: @environment)]
      end
    end

    def inspect_targets(selection, expected_mode:, source: nil)
      expand_selection(selection).to_h do |runtime|
        target = @paths.adapter_target(runtime, environment: @environment)
        expected = expected_mode == "release" ? @paths.release_adapter_source(runtime) : File.join(source, "adapters", runtime, "railspress")
        status = if !File.exist?(target) && !File.symlink?(target)
          "missing"
        elsif exact_link?(target, expected, literal_source: expected_mode == "release")
          "ok"
        else
          "conflict"
        end
        [runtime, { "status" => status, "target" => target, "expected" => expected }]
      end
    end

    def remove_created_release(runtimes)
      expand_selection(runtimes).each do |runtime|
        target = @paths.adapter_target(runtime, environment: @environment)
        expected = @paths.release_adapter_source(runtime)
        File.unlink(target) if exact_link?(target, expected, literal_source: true)
      end
    end

    def remove_created_source(runtimes, source_root)
      expand_selection(runtimes).each do |runtime|
        target = @paths.adapter_target(runtime, environment: @environment)
        expected = File.join(source_root, "adapters", runtime, "railspress")
        File.unlink(target) if exact_link?(target, expected, literal_source: false)
      end
    end

    private

    def install_link(runtime, source, literal_source:, dry_run:)
      created = false
      target = @paths.adapter_target(runtime, environment: @environment)
      ensure_available!(runtime, target, source, literal_source:)
      if exact_link?(target, source, literal_source:)
        @output.puts "RailsPress #{LABELS.fetch(runtime)} skill is already installed: #{target} -> #{source}"
        return :existing
      end
      @output.puts "Would install RailsPress #{LABELS.fetch(runtime)} skill: #{target} -> #{source}" if dry_run
      return :dry_run if dry_run

      @paths.ensure_adapter_parent!(runtime, environment: @environment)
      File.symlink(source, target)
      created = true
      @output.puts "Installed RailsPress #{LABELS.fetch(runtime)} skill: #{target} -> #{source}"
      :created
    rescue Errno::EEXIST
      return install_link(runtime, source, literal_source:, dry_run:) if exact_link?(target, source, literal_source:)
      raise ConflictError.new("install target changed concurrently: #{target}", exit_status: 5, code: "adapter_conflict")
    rescue SystemCallError => error
      File.unlink(target) if created && exact_link?(target, source, literal_source:)
      raise ConflictError.new("cannot install adapter at #{target}: #{error.message}", exit_status: 5, code: "adapter_conflict")
    rescue StandardError
      File.unlink(target) if created && exact_link?(target, source, literal_source:)
      raise
    end

    def ensure_available!(runtime, target, source, literal_source: true)
      return unless File.exist?(target) || File.symlink?(target)
      return if exact_link?(target, source, literal_source:)

      if legacy_source_link?(runtime, target)
        raise ConflictError.new(
          "source-installed RailsPress skill requires explicit migration: #{target}; run railspress-agent migrate-source-install #{runtime}",
          exit_status: 5,
          code: "source_migration_required"
        )
      end
      description = File.symlink?(target) ? "symlink to #{File.readlink(target)}" : "non-symlink"
      raise ConflictError.new("refusing to replace existing #{description}: #{target}", exit_status: 5, code: "adapter_conflict")
    end

    def exact_link?(target, expected, literal_source:)
      return false unless File.symlink?(target)
      actual_text = File.readlink(target)
      actual = File.expand_path(actual_text, File.dirname(target))
      return actual == File.expand_path(expected) if literal_source

      File.realpath(actual) == File.realpath(expected)
    rescue SystemCallError
      false
    end

    def legacy_source_link?(runtime, target)
      return false unless File.symlink?(target)
      actual = File.expand_path(File.readlink(target), File.dirname(target))
      root = actual.delete_suffix(File.join("adapters", runtime, "railspress")).delete_suffix(File::SEPARATOR)
      return false if root == actual

      File.file?(File.join(actual, "SKILL.md")) &&
        File.file?(File.join(root, "AGENTS.md")) &&
        File.file?(File.join(root, "scripts", "install-skill"))
    rescue SystemCallError
      false
    end
  end
end
