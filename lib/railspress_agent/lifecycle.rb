# frozen_string_literal: true

require "fileutils"
require "json"
require "securerandom"
require "tmpdir"

module RailspressAgent
  class Lifecycle
    SHIM_TARGET = "../agent/current/bin/railspress-agent"

    def initialize(paths: Paths.new, environment: ENV, output: $stdout)
      @paths = paths
      @environment = environment
      @output = output
      @adapters = AdapterInstaller.new(paths, environment:, output:)
    end

    def install_source(selection, checkout:, dry_run: false, locked: false)
      return with_lock { install_source(selection, checkout:, dry_run:, locked: true) } if !dry_run && !locked

      source = File.realpath(checkout)
      existing = Metadata.read(@paths.source_metadata, expected_mode: "source")
      if existing && existing.fetch("source") != source
        raise ConflictError.new("a different source checkout is already managed: #{existing.fetch("source")}", exit_status: 5, code: "source_conflict")
      end
      preflight_shim(File.join(source, "bin", "railspress-agent"))
      @paths.ensure_source_directories! unless dry_run
      created_adapters = @adapters.install_source(selection, source, dry_run:)
      source_shim = File.join(source, "bin", "railspress-agent")
      created_shim = false
      begin
        created_shim = install_shim(source_shim, dry_run:)
        targets = existing&.fetch("adapters", {}) || {}
        targets = targets.merge(@adapters.targets(selection))
        Metadata.write(@paths.source_metadata, source_payload(source, targets)) unless dry_run
      rescue StandardError
        @adapters.remove_created_source(created_adapters, source)
        remove_source_shim_if_exact(source_shim) if created_shim
        raise
      end
      @output.puts "RailsPress Agent source install: #{source}"
      source
    end

    def install_archive(archive:, version:, sha256:, selection: "all", dry_run: false)
      refuse_root!
      Distribution.validate_version!(version)
      unless sha256.to_s.match?(/\A[a-f0-9]{64}\z/)
        raise UsageError.new("expected a lowercase SHA-256 digest", exit_status: 64, code: "invalid_checksum")
      end

      Dir.mktmpdir("railspress-agent-validate-") do |temporary|
        extracted = Archive.validate_and_extract(archive, destination: temporary, expected_version: version, expected_sha256: sha256)
        if dry_run
          @adapters.preflight_release(selection)
          @output.puts "Would install RailsPress Agent #{version} from #{archive}"
          return { version:, active: false, dry_run: true }
        end

        with_lock(prepare_application: true) do
          install_validated_directory(extracted, version:, selection:)
        end
      end
    end

    def install_validated_directory(extracted, version:, selection:)
      @adapters.preflight_release(selection)
      existing_state = Metadata.read(@paths.install_metadata, expected_mode: "release")
      source_state = Metadata.read(@paths.source_metadata, expected_mode: "source")
      validate_pointer_state!(@paths.current, existing_state&.fetch("active", nil))
      validate_pointer_state!(@paths.previous, existing_state&.fetch("previous", nil))
      final = @paths.installed_version_path(version)
      if File.exist?(final) || File.symlink?(final)
        unless File.directory?(final) && !File.symlink?(final)
          raise ConflictError.new("installed version path is not a directory: #{final}", exit_status: 5, code: "version_conflict")
        end
        Archive.validate_extracted(final, expected_version: version)
      else
        File.rename(extracted, final)
      end

      old_active = active_version
      old_previous = previous_version
      created_shim = false
      created_adapters = []
      current_switched = false
      previous_switched = false
      begin
        switch_pointer(@paths.current, version, expected_old: old_active)
        current_switched = true
        created_shim = install_release_shim(source_state)
        created_adapters = @adapters.install_release(selection)
        versions = (Array(existing_state&.fetch("versions", [])) + [version]).uniq.sort
        previous = old_active == version ? existing_state&.fetch("previous", nil) : old_active
        if previous
          switch_pointer(@paths.previous, previous, expected_old: old_previous, allow_missing: true)
          previous_switched = true
        end
        state = release_payload(
          active: version,
          previous:,
          versions:,
          adapters: (existing_state&.fetch("adapters", {}) || {}).merge(@adapters.targets(selection))
        )
        verify_activation!(final, version:, selection:, source_state:)
        Metadata.write(@paths.install_metadata, state)
      rescue StandardError
        restore_pointer(@paths.current, old_active, expected_current: version) if current_switched
        restore_pointer(@paths.previous, old_previous, expected_current: previous) if previous_switched
        @adapters.remove_created_release(created_adapters)
        remove_shim_if_exact if created_shim
        raise
      end
      @output.puts "Installed RailsPress Agent #{version}"
      { version:, previous: old_active, active: true }
    end

    def rollback(version = nil, dry_run: false)
      if dry_run
        state = Metadata.read(@paths.install_metadata, expected_mode: "release") ||
          raise(ConflictError.new("no release installation found", exit_status: 5, code: "not_installed"))
        target = version || state["previous"]
        raise ConflictError.new("no previous release is available", exit_status: 5, code: "no_rollback") unless target
        Distribution.validate_version!(target)
        Archive.validate_extracted(@paths.installed_version_path(target), expected_version: target)
        @output.puts "Would roll back RailsPress Agent from #{state.fetch("active")} to #{target}"
        return target
      end

      target = nil
      with_lock do
        state = Metadata.read(@paths.install_metadata, expected_mode: "release") ||
          raise(ConflictError.new("no release installation found", exit_status: 5, code: "not_installed"))
        target = version || state["previous"]
        raise ConflictError.new("no previous release is available", exit_status: 5, code: "no_rollback") unless target
        Distribution.validate_version!(target)
        Archive.validate_extracted(@paths.installed_version_path(target), expected_version: target)
        old = state.fetch("active")
        old_previous = previous_version
        current_switched = false
        previous_switched = false
        begin
          switch_pointer(@paths.current, target, expected_old: old)
          current_switched = true
          unless old == target
            switch_pointer(@paths.previous, old, expected_old: old_previous, allow_missing: true)
            previous_switched = true
          end
          state["active"] = target
          state["previous"] = old unless old == target
          Metadata.write(@paths.install_metadata, state)
        rescue StandardError
          restore_pointer(@paths.current, old, expected_current: target) if current_switched
          restore_pointer(@paths.previous, old_previous, expected_current: old) if previous_switched
          raise
        end
      end
      @output.puts "Rolled back RailsPress Agent to #{target}"
      target
    end

    def migrate_source(selection, dry_run: false, locked: false)
      return with_lock { migrate_source(selection, dry_run:, locked: true) } if !dry_run && !locked

      state = Metadata.read(@paths.install_metadata, expected_mode: "release") ||
        raise(ConflictError.new("install a release core before migrating source adapters", exit_status: 5, code: "not_installed"))
      source_state = Metadata.read(@paths.source_metadata, expected_mode: "source") ||
        raise(ConflictError.new("no managed source installation found", exit_status: 5, code: "not_installed"))
      source_shim = File.join(source_state.fetch("source"), "bin", "railspress-agent")
      unless File.symlink?(@paths.shim) && [source_shim, SHIM_TARGET].include?(File.readlink(@paths.shim))
        raise ConflictError.new("refusing to migrate changed command shim: #{@paths.shim}", exit_status: 5, code: "shim_conflict")
      end
      originals = @adapters.migrate_source(selection, dry_run:)
      return if dry_run
      old_state = Marshal.load(Marshal.dump(state))
      old_source_state = Marshal.load(Marshal.dump(source_state))
      shim_changed = false
      if File.readlink(@paths.shim) == source_shim
        File.unlink(@paths.shim)
        File.symlink(SHIM_TARGET, @paths.shim)
        shim_changed = true
      end
      begin
        state["adapters"].merge!(@adapters.targets(selection))
        Metadata.write(@paths.install_metadata, state)
        migrated = @adapters.expand_selection(selection)
        source_state["adapters"].reject! { |runtime, _target| migrated.include?(runtime) }
        if source_state.fetch("adapters").empty?
          File.unlink(@paths.source_metadata)
        else
          Metadata.write(@paths.source_metadata, source_state)
        end
      rescue StandardError
        @adapters.rollback_source_migration(originals)
        if shim_changed && File.symlink?(@paths.shim) && File.readlink(@paths.shim) == SHIM_TARGET
          File.unlink(@paths.shim)
          File.symlink(source_shim, @paths.shim)
        end
        Metadata.write(@paths.install_metadata, old_state)
        Metadata.write(@paths.source_metadata, old_source_state)
        raise
      end
    end

    def install_adapters(selection, dry_run: false, locked: false)
      return with_lock { install_adapters(selection, dry_run:, locked: true) } if !dry_run && !locked

      state = Metadata.read(@paths.install_metadata, expected_mode: "release") ||
        raise(ConflictError.new("no release installation found", exit_status: 5, code: "not_installed"))
      @adapters.preflight_release(selection)
      targets, created = @adapters.install_release_adapters(selection, dry_run:)
      return targets if dry_run
      state["adapters"].merge!(targets)
      begin
        Metadata.write(@paths.install_metadata, state)
      rescue StandardError
        @adapters.remove_created_release(created)
        raise
      end
      targets
    end

    def uninstall(selection = nil, dry_run: false, locked: false)
      return with_lock { uninstall(selection, dry_run:, locked: true) } if !dry_run && !locked

      release_state = Metadata.read(@paths.install_metadata, expected_mode: "release")
      source_state = Metadata.read(@paths.source_metadata, expected_mode: "source")
      mode = release_state ? "release" : (source_state ? "source" : nil)
      raise ConflictError.new("no managed RailsPress Agent installation found", exit_status: 5, code: "not_installed") unless mode

      if selection
        runtimes = @adapters.expand_selection(selection)
        managed = (release_state || source_state).fetch("adapters", {}).keys
        unmanaged = runtimes - managed
        unless unmanaged.empty?
          raise ConflictError.new("adapter is not managed by this installation: #{unmanaged.first}", exit_status: 5, code: "adapter_conflict")
        end
        @adapters.remove(selection, expected_mode: mode, dry_run:)
        unless dry_run
          state = release_state || source_state
          runtimes.each { |runtime| state.fetch("adapters").delete(runtime) }
          Metadata.write(mode == "release" ? @paths.install_metadata : @paths.source_metadata, state)
        end
        return
      end

      state = release_state || source_state
      adapters = state.fetch("adapters", {}).keys
      release_with_source = release_state && source_state
      source_shim = source_state && File.join(source_state.fetch("source"), "bin", "railspress-agent")
      preserve_source_shim = release_with_source && File.symlink?(@paths.shim) && File.readlink(@paths.shim) == source_shim
      preflight_uninstall(state, mode:, adapters:, preserve_source_shim:)
      @adapters.remove(adapters, expected_mode: mode, dry_run:) unless adapters.empty?
      remove_shim(dry_run:) unless preserve_source_shim
      if dry_run
        @output.puts "Would uninstall RailsPress Agent application; tokens and bindings would be preserved"
        return
      end

      if mode == "release"
        remove_pointer(@paths.current)
        remove_pointer(@paths.previous)
        Array(state["versions"]).each { |version| remove_owned_version(version) }
        File.unlink(@paths.install_metadata) if File.exist?(@paths.install_metadata)
        remove_empty_directory(@paths.versions_root)
        remove_empty_directory(@paths.agent_root)
      else
        File.unlink(@paths.source_metadata) if File.exist?(@paths.source_metadata)
      end
      remove_empty_directory(@paths.bin_root)
      @output.puts "Uninstalled RailsPress Agent application; tokens and bindings were preserved"
    end

    def doctor(start: nil)
      issues = []
      release_state = Metadata.read(@paths.install_metadata, expected_mode: "release")
      source_state = Metadata.read(@paths.source_metadata, expected_mode: "source")
      mode = release_state ? "release" : (source_state ? "source" : "unmanaged")
      active = release_state&.fetch("active", nil)
      if release_state
        issues << "current pointer does not match metadata" unless active_version == active
        begin
          Archive.validate_extracted(@paths.installed_version_path(active), expected_version: active)
        rescue Error => error
          issues << error.message
        end
      elsif source_state
        issues << "source checkout is unavailable" unless File.directory?(source_state.fetch("source"))
      else
        issues << "RailsPress Agent is not installed"
      end
      state = release_state || source_state
      adapter_status = if state
        @adapters.inspect_targets(
          state.fetch("adapters", {}).keys,
          expected_mode: state.fetch("mode"),
          source: state["source"]
        )
      else
        {}
      end
      adapter_status.each do |runtime, details|
        issues << "#{runtime} adapter is #{details.fetch("status")}" unless details.fetch("status") == "ok"
      end
      expected_shim = release_state ? SHIM_TARGET : (source_state && File.join(source_state.fetch("source"), "bin", "railspress-agent"))
      if expected_shim && !(File.symlink?(@paths.shim) && File.readlink(@paths.shim) == expected_shim)
        issues << "command shim is missing or changed"
      end
      ruby_comparison = ruby_version_tuple(RUBY_VERSION) <=> ruby_version_tuple(Distribution::MINIMUM_RUBY)
      issues << "Ruby #{Distribution::MINIMUM_RUBY}+ is required" if ruby_comparison.negative?
      payload = {
        "status" => issues.empty? ? "ok" : "broken",
        "version" => VERSION,
        "ruby" => RUBY_VERSION,
        "mode" => mode,
        "active" => active,
        "root" => @paths.agent_root,
        "shim" => @paths.shim,
        "adapters" => adapter_status,
        "issues" => issues
      }
      if start
        require File.expand_path("../../scripts/lib/project_config", __dir__)
        validation = RailsPressProjectConfig.validate(start, environment: @environment)
        project = validation.exit_status.zero? ? RailsPressProjectConfig.check_trust(validation) : validation
        payload["project"] = project.payload
        issues << "project configuration status is #{project.payload.fetch(:status, project.payload["status"])}" unless [0, 3].include?(project.exit_status)
        payload["status"] = issues.empty? ? "ok" : "broken"
      end
      payload
    end

    def active_version
      pointer_version(@paths.current)
    end

    def previous_version
      pointer_version(@paths.previous)
    end

    private

    def with_lock(prepare_application: false)
      @paths.ensure_lock_directory!
      File.open(@paths.lock_file, File::RDWR | File::CREAT, 0o600) do |file|
        file.chmod(0o600)
        unless file.flock(File::LOCK_EX)
          raise ConflictError.new("cannot acquire installation lock", exit_status: 5, code: "lock_failed")
        end
        @paths.ensure_application_directories! if prepare_application
        yield
      end
    end

    def switch_pointer(path, version, expected_old:, allow_missing: false)
      current_value = pointer_version(path)
      exists = File.exist?(path) || File.symlink?(path)
      if exists && current_value.nil?
        raise ConflictError.new("refusing to replace an unmanaged pointer target: #{path}", exit_status: 5, code: "pointer_conflict")
      end
      unless current_value == expected_old || (allow_missing && current_value.nil?)
        raise ConflictError.new("managed pointer changed concurrently: #{path}", exit_status: 5, code: "pointer_conflict")
      end
      target = File.join("versions", version)
      temporary = File.join(File.dirname(path), ".#{File.basename(path)}-#{Process.pid}-#{SecureRandom.hex(6)}")
      File.symlink(target, temporary)
      observed = pointer_version(path)
      observed_exists = File.exist?(path) || File.symlink?(path)
      unless observed == current_value && observed_exists == exists
        raise ConflictError.new("managed pointer changed concurrently: #{path}", exit_status: 5, code: "pointer_conflict")
      end
      File.rename(temporary, path)
      Metadata.fsync_directory(File.dirname(path))
    ensure
      File.unlink(temporary) if defined?(temporary) && temporary && (File.exist?(temporary) || File.symlink?(temporary))
    end

    def restore_pointer(path, version, expected_current: nil)
      actual = pointer_version(path)
      unless actual == expected_current || (actual.nil? && expected_current.nil?)
        raise ConflictError.new("managed pointer changed before recovery: #{path}", exit_status: 5, code: "pointer_conflict")
      end
      if version
        temporary = File.join(File.dirname(path), ".restore-#{Process.pid}-#{SecureRandom.hex(6)}")
        File.symlink(File.join("versions", version), temporary)
        File.rename(temporary, path)
      else
        File.unlink(path) if File.symlink?(path)
      end
    ensure
      File.unlink(temporary) if defined?(temporary) && temporary && (File.exist?(temporary) || File.symlink?(temporary))
    end

    def pointer_version(path)
      return nil unless File.symlink?(path)
      target = File.readlink(path)
      match = target.match(%r{\Aversions/([^/]+)\z})
      return nil unless match && RailspressAgent.valid_version?(match[1])
      match[1]
    end

    def validate_pointer_state!(path, expected)
      exists = File.exist?(path) || File.symlink?(path)
      if expected
        unless exists && pointer_version(path) == expected
          raise ConflictError.new("managed pointer does not match installation metadata: #{path}", exit_status: 5, code: "pointer_conflict")
        end
      elsif exists
        raise ConflictError.new("refusing unmanaged pointer target: #{path}", exit_status: 5, code: "pointer_conflict")
      end
    end

    def install_shim(target, dry_run: false)
      if File.exist?(@paths.shim) || File.symlink?(@paths.shim)
        return false if File.symlink?(@paths.shim) && File.readlink(@paths.shim) == target
        raise ConflictError.new("refusing to replace existing command shim: #{@paths.shim}", exit_status: 5, code: "shim_conflict")
      end
      @output.puts "Would install command shim: #{@paths.shim} -> #{target}" if dry_run
      return false if dry_run
      @paths.ensure_source_directories!
      File.symlink(target, @paths.shim)
      true
    rescue Errno::EEXIST
      return false if File.symlink?(@paths.shim) && File.readlink(@paths.shim) == target
      raise ConflictError.new("command shim changed concurrently: #{@paths.shim}", exit_status: 5, code: "shim_conflict")
    end

    def install_release_shim(source_state)
      if source_state
        source_target = File.join(source_state.fetch("source"), "bin", "railspress-agent")
        return false if File.symlink?(@paths.shim) && File.readlink(@paths.shim) == source_target
      end
      install_shim(SHIM_TARGET)
    end

    def preflight_shim(target)
      return unless File.exist?(@paths.shim) || File.symlink?(@paths.shim)
      return if File.symlink?(@paths.shim) && File.readlink(@paths.shim) == target

      raise ConflictError.new("refusing to replace existing command shim: #{@paths.shim}", exit_status: 5, code: "shim_conflict")
    end

    def remove_shim(dry_run: false)
      return unless File.exist?(@paths.shim) || File.symlink?(@paths.shim)
      owned_targets = [SHIM_TARGET]
      source_state = Metadata.read(@paths.source_metadata, expected_mode: "source")
      owned_targets << File.join(source_state.fetch("source"), "bin", "railspress-agent") if source_state
      unless File.symlink?(@paths.shim) && owned_targets.include?(File.readlink(@paths.shim))
        raise ConflictError.new("refusing to remove changed command shim: #{@paths.shim}", exit_status: 5, code: "shim_conflict")
      end
      @output.puts "Would remove command shim: #{@paths.shim}" if dry_run
      File.unlink(@paths.shim) unless dry_run
    end

    def remove_shim_if_exact
      File.unlink(@paths.shim) if File.symlink?(@paths.shim) && File.readlink(@paths.shim) == SHIM_TARGET
    end

    def remove_source_shim_if_exact(target)
      File.unlink(@paths.shim) if File.symlink?(@paths.shim) && File.readlink(@paths.shim) == target
    end

    def remove_pointer(path)
      return unless File.exist?(path) || File.symlink?(path)
      unless File.symlink?(path) && pointer_version(path)
        raise ConflictError.new("refusing to remove changed managed pointer: #{path}", exit_status: 5, code: "pointer_conflict")
      end
      File.unlink(path)
    end

    def remove_owned_version(version)
      path = @paths.installed_version_path(version)
      return unless File.exist?(path)
      unless @paths.direct_child?(path, @paths.versions_root) && File.directory?(path) && !File.symlink?(path)
        raise ConflictError.new("refusing unsafe version removal: #{path}", exit_status: 5, code: "version_conflict")
      end
      Archive.validate_extracted(path, expected_version: version)
      FileUtils.remove_entry_secure(path)
    end

    def remove_empty_directory(path)
      Dir.rmdir(path) if File.directory?(path) && Dir.empty?(path)
    rescue Errno::ENOTEMPTY
      nil
    end

    def preflight_uninstall(state, mode:, adapters:, preserve_source_shim:)
      @adapters.validate_removal(adapters, expected_mode: mode) unless adapters.empty?
      unless preserve_source_shim
        expected = mode == "release" ? SHIM_TARGET : File.join(state.fetch("source"), "bin", "railspress-agent")
        unless File.symlink?(@paths.shim) && File.readlink(@paths.shim) == expected
          raise ConflictError.new("refusing to remove changed command shim: #{@paths.shim}", exit_status: 5, code: "shim_conflict")
        end
      end
      return unless mode == "release"

      unless active_version == state.fetch("active") && previous_version == state["previous"]
        raise ConflictError.new("managed release pointers do not match installation metadata", exit_status: 5, code: "pointer_conflict")
      end
      Array(state.fetch("versions")).each do |version|
        Archive.validate_extracted(@paths.installed_version_path(version), expected_version: version)
      end
    end

    def release_payload(active:, previous:, versions:, adapters:)
      {
        "schema" => Distribution::SCHEMA_VERSION,
        "mode" => "release",
        "repository" => Distribution::REPOSITORY,
        "active" => active,
        "previous" => previous,
        "versions" => versions,
        "adapters" => adapters
      }
    end

    def verify_activation!(release_root, version:, selection:, source_state:)
      unless active_version == version
        raise InvalidReleaseError.new("activated release pointer failed verification", exit_status: 4, code: "activation_failed")
      end
      Archive.validate_extracted(release_root, expected_version: version)
      adapter_status = @adapters.inspect_targets(selection, expected_mode: "release")
      unless adapter_status.values.all? { |details| details.fetch("status") == "ok" }
        raise InvalidReleaseError.new("activated release adapters failed verification", exit_status: 4, code: "activation_failed")
      end
      allowed_shims = [SHIM_TARGET]
      allowed_shims << File.join(source_state.fetch("source"), "bin", "railspress-agent") if source_state && @adapters.expand_selection(selection).empty?
      unless File.symlink?(@paths.shim) && allowed_shims.include?(File.readlink(@paths.shim))
        raise InvalidReleaseError.new("activated release command shim failed verification", exit_status: 4, code: "activation_failed")
      end
    end

    def source_payload(source, adapters)
      {
        "schema" => Distribution::SCHEMA_VERSION,
        "mode" => "source",
        "repository" => Distribution::REPOSITORY,
        "source" => source,
        "adapters" => adapters
      }
    end

    def refuse_root!
      return unless Process.uid.zero?
      raise UnsafePathError.new("refusing to install RailsPress Agent as root", exit_status: 3, code: "root_install")
    end

    def ruby_version_tuple(value)
      value.split(".").first(3).map(&:to_i).then { |parts| parts.fill(0, parts.length...3) }
    end
  end
end
