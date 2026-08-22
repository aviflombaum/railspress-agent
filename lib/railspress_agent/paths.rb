# frozen_string_literal: true

require "pathname"
require "shellwords"

module RailspressAgent
  class Paths
    attr_reader :home, :railspress_root, :agent_root, :versions_root, :current,
      :previous, :install_metadata, :source_metadata, :lock_file, :bin_root, :shim

    def initialize(environment: ENV, uid: Process.uid)
      value = environment["HOME"]
      unless value&.start_with?(File::SEPARATOR)
        raise UnsafePathError.new("HOME must be an absolute path", exit_status: 3, code: "unsafe_home")
      end
      if value.bytesize > 4096 || value.match?(/[\x00-\x1f\x7f]/)
        raise UnsafePathError.new("HOME contains invalid characters", exit_status: 3, code: "unsafe_home")
      end

      expanded = File.expand_path(value)
      unless File.directory?(expanded)
        raise UnsafePathError.new("HOME must name an existing directory: #{expanded}", exit_status: 3, code: "unsafe_home")
      end
      if File.symlink?(expanded)
        raise UnsafePathError.new("HOME must not be a symlink: #{expanded}", exit_status: 3, code: "unsafe_home")
      end

      stat = File.lstat(expanded)
      unless stat.uid == uid
        raise UnsafePathError.new("HOME is not owned by the current user: #{expanded}", exit_status: 3, code: "unsafe_home")
      end

      @home = File.realpath(expanded)
      @railspress_root = File.join(home, ".railspress")
      @agent_root = File.join(railspress_root, "agent")
      @versions_root = File.join(agent_root, "versions")
      @current = File.join(agent_root, "current")
      @previous = File.join(agent_root, "previous")
      @install_metadata = File.join(agent_root, "install.json")
      @source_metadata = File.join(railspress_root, "source-install.json")
      @lock_file = File.join(railspress_root, "agent.lock")
      @bin_root = File.join(railspress_root, "bin")
      @shim = File.join(bin_root, "railspress-agent")
      @uid = uid
    end

    def ensure_application_directories!
      ensure_private_directory(railspress_root)
      if File.directory?(File.join(agent_root, ".git")) || File.file?(File.join(agent_root, ".git"))
        raise ConflictError.new(
          "release installation root is a Git checkout: #{agent_root}; move the source checkout before installing a release",
          exit_status: 5,
          code: "source_checkout_conflict"
        )
      end
      ensure_private_directory(agent_root)
      ensure_private_directory(versions_root)
      ensure_private_directory(bin_root)
    end

    def ensure_source_directories!
      ensure_private_directory(railspress_root)
      ensure_private_directory(bin_root)
    end

    def ensure_lock_directory!
      ensure_private_directory(railspress_root)
    end

    def ensure_private_directory(path)
      if File.symlink?(path)
        raise UnsafePathError.new("managed directory must not be a symlink: #{path}", exit_status: 3, code: "unsafe_path")
      elsif File.exist?(path)
        stat = File.lstat(path)
        raise UnsafePathError.new("managed path must be a directory: #{path}", exit_status: 3, code: "unsafe_path") unless stat.directory?
        raise UnsafePathError.new("managed directory must be current-user-owned: #{path}", exit_status: 3, code: "unsafe_path") unless stat.uid == @uid
        unless (stat.mode & 0o077).zero?
          mode = format("%04o", stat.mode & 0o777)
          command = "chmod 700 -- #{Shellwords.escape(path)}"
          setup_hint = path == railspress_root ? " or use --interactive/--fix-permissions during installation" : ""
          raise UnsafePathError.new(
            "managed directory has mode #{mode}; expected 0700: #{path}. Run `#{command}`#{setup_hint}",
            exit_status: 3,
            code: "unsafe_path"
          )
        end
      else
        parent = File.dirname(path)
        ensure_private_directory(parent) if within_railspress?(parent) && parent != path && !File.exist?(parent)
        Dir.mkdir(path, 0o700)
      end
      path
    rescue Errno::EEXIST
      ensure_private_directory(path)
    rescue SystemCallError => error
      raise UnsafePathError.new("cannot prepare managed directory #{path}: #{error.message}", exit_status: 3, code: "unsafe_path")
    end

    def runtime_home(runtime, environment: ENV)
      configured = case runtime
      when "codex"
        environment.fetch("CODEX_HOME", File.join(home, ".codex"))
      when "claude"
        environment.fetch("CLAUDE_HOME", File.join(home, ".claude"))
      else
        raise UsageError.new("unsupported agent runtime: #{runtime}", exit_status: 64, code: "unsupported_runtime")
      end
      unless configured.start_with?(File::SEPARATOR)
        raise UnsafePathError.new("#{runtime.upcase}_HOME must be an absolute path", exit_status: 3, code: "unsafe_runtime_home")
      end
      expanded = File.expand_path(configured)
      if File.symlink?(expanded)
        raise UnsafePathError.new("runtime home must not be a symlink: #{expanded}", exit_status: 3, code: "unsafe_runtime_home")
      end
      if File.exist?(expanded)
        stat = File.lstat(expanded)
        unless stat.directory? && stat.uid == @uid && (stat.mode & 0o022).zero?
          raise UnsafePathError.new("runtime home must be current-user-owned and not group/world-writable: #{expanded}", exit_status: 3, code: "unsafe_runtime_home")
        end
      end
      canonicalize_missing_path(expanded)
    end

    def adapter_target(runtime, environment: ENV)
      root = runtime_home(runtime, environment:)
      skills = File.join(root, "skills")
      if File.symlink?(skills)
        raise UnsafePathError.new("runtime skills directory must not be a symlink: #{skills}", exit_status: 3, code: "unsafe_runtime_home")
      end
      if File.exist?(skills)
        stat = File.lstat(skills)
        unless stat.directory? && stat.uid == @uid && (stat.mode & 0o022).zero?
          raise UnsafePathError.new("runtime skills directory must be current-user-owned and not group/world-writable: #{skills}", exit_status: 3, code: "unsafe_runtime_home")
        end
      end
      File.join(skills, "railspress")
    end

    def ensure_adapter_parent!(runtime, environment: ENV)
      root = runtime_home(runtime, environment:)
      ensure_safe_runtime_directory(root)
      ensure_safe_runtime_directory(File.join(root, "skills"))
    end

    def release_adapter_source(runtime)
      File.join(current, "adapters", runtime, "railspress")
    end

    def installed_version_path(version)
      Distribution.validate_version!(version)
      File.join(versions_root, version)
    end

    def direct_child?(path, parent)
      File.dirname(File.expand_path(path)) == File.expand_path(parent)
    end

    private

    def within_railspress?(path)
      expanded = File.expand_path(path)
      expanded == railspress_root || expanded.start_with?(railspress_root + File::SEPARATOR)
    end

    def canonicalize_missing_path(path)
      missing = []
      current = path
      until File.exist?(current) || File.symlink?(current)
        missing.unshift(File.basename(current))
        parent = File.dirname(current)
        raise UnsafePathError.new("cannot resolve runtime home: #{path}", exit_status: 3, code: "unsafe_runtime_home") if parent == current
        current = parent
      end
      validate_runtime_directory!(current, "runtime home ancestor")
      File.join(File.realpath(current), *missing)
    end

    def ensure_safe_runtime_directory(path)
      if File.symlink?(path)
        raise UnsafePathError.new("runtime directory must not be a symlink: #{path}", exit_status: 3, code: "unsafe_runtime_home")
      elsif File.exist?(path)
        validate_runtime_directory!(path, "runtime directory")
      else
        parent = File.dirname(path)
        ensure_safe_runtime_directory(parent)
        Dir.mkdir(path, 0o700)
        validate_runtime_directory!(path, "runtime directory")
      end
      path
    rescue Errno::EEXIST
      ensure_safe_runtime_directory(path)
    rescue UnsafePathError
      raise
    rescue SystemCallError => error
      raise UnsafePathError.new("cannot prepare runtime directory #{path}: #{error.message}", exit_status: 3, code: "unsafe_runtime_home")
    end

    def validate_runtime_directory!(path, label)
      stat = File.lstat(path)
      unless stat.directory? && !stat.symlink? && stat.uid == @uid && (stat.mode & 0o022).zero?
        raise UnsafePathError.new("#{label} must be current-user-owned and not group/world-writable: #{path}", exit_status: 3, code: "unsafe_runtime_home")
      end
    end
  end
end
