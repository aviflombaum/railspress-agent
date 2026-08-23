# frozen_string_literal: true

module RailspressAgent
  class InstallSetup
    PATH_MARKER = "# RailsPress Agent PATH"
    PATH_BLOCK = <<~SH.freeze
      #{PATH_MARKER}
      case ":$PATH:" in
        *":$HOME/.railspress/bin:"*) ;;
        *) export PATH="$HOME/.railspress/bin:$PATH" ;;
      esac
    SH
    MAX_PROFILE_BYTES = 1024 * 1024

    Action = Data.define(:profile)

    def initialize(paths:, environment: ENV, output: $stdout, terminal: :auto, uid: Process.uid)
      @paths = paths
      @environment = environment
      @output = output
      @terminal = terminal
      @uid = uid
    end

    def prepare(interactive: nil, fix_permissions: false, add_to_path: false, profile: nil, dry_run: false)
      if profile && !add_to_path
        raise UsageError.new("--profile requires --add-to-path", exit_status: 64, code: "usage")
      end

      interactive = auto_interactive? if interactive.nil?
      prepare_permissions(interactive:, fix_permissions:, dry_run:)
      selected_profile = prepare_profile(interactive:, add_to_path:, profile:, dry_run:)
      Action.new(selected_profile)
    end

    def finish(action, dry_run: false)
      return unless action.profile

      if dry_run
        @output.puts "Would add #{@paths.bin_root} to PATH in #{action.profile}"
      else
        append_path(action.profile)
        @output.puts "Added #{@paths.bin_root} to PATH in #{action.profile}"
        @output.puts "Restart your shell or run: export PATH=\"$HOME/.railspress/bin:$PATH\""
      end
    end

    private

    def prepare_permissions(interactive:, fix_permissions:, dry_run:)
      path = @paths.railspress_root
      return unless File.exist?(path) || File.symlink?(path)

      stat = File.lstat(path)
      return unless stat.directory? && !stat.symlink? && stat.uid == @uid
      return if (stat.mode & 0o077).zero?

      current_mode = format("%04o", stat.mode & 0o777)
      if dry_run && (interactive || fix_permissions)
        @output.puts "Would change #{path} permissions from #{current_mode} to 0700"
        return
      end

      approved = fix_permissions || (interactive && confirm(
        "#{path} has permissions #{current_mode}; RailsPress requires 0700 because it stores credentials. Change permissions to 0700?"
      ))
      if interactive && !approved
        raise UnsafePathError.new(
          "permission change declined; #{path} must have mode 0700 before installation",
          exit_status: 3,
          code: "unsafe_path"
        )
      end
      return unless approved

      open_owned_directory(path) do |directory|
        directory.chmod(0o700)
      end
      @output.puts "Changed #{path} permissions from #{current_mode} to 0700"
    rescue SystemCallError => error
      raise UnsafePathError.new("cannot repair managed directory #{path}: #{error.message}", exit_status: 3, code: "unsafe_path")
    end

    def prepare_profile(interactive:, add_to_path:, profile:, dry_run:)
      return unless interactive || add_to_path
      return if path_active?

      candidate = profile ? validate_profile_path(profile) : detected_profile
      unless candidate
        message = "cannot determine a startup file for SHELL=#{@environment.fetch("SHELL", "(unset)").inspect}; " \
          "use --add-to-path --profile /absolute/path or add #{@paths.bin_root} manually"
        raise UsageError.new(message, exit_status: 64, code: "unknown_shell") if add_to_path
        @output.puts "RailsPress Agent: #{message}"
        return
      end

      candidate = validate_profile_path(candidate)
      return if profile_configured?(candidate)
      return candidate if add_to_path || dry_run

      candidate if confirm("#{@paths.bin_root} is not on PATH. Add it to #{candidate}?")
    end

    def detected_profile
      case File.basename(@environment.fetch("SHELL", ""))
      when "zsh" then File.join(@paths.home, ".zshrc")
      when "bash" then File.join(@paths.home, ".bashrc")
      when "sh", "dash", "ksh" then File.join(@paths.home, ".profile")
      end
    end

    def validate_profile_path(path)
      if path.bytesize > 4096 || path.match?(/[\x00-\x1f\x7f]/)
        raise UnsafePathError.new("shell profile contains invalid characters", exit_status: 3, code: "unsafe_profile")
      end
      unless path.start_with?(File::SEPARATOR)
        raise UnsafePathError.new("shell profile must be an absolute path: #{path}", exit_status: 3, code: "unsafe_profile")
      end

      requested = File.expand_path(path)
      if File.symlink?(requested)
        raise UnsafePathError.new("shell profile must not be a symlink: #{requested}", exit_status: 3, code: "unsafe_profile")
      elsif File.exist?(requested)
        expanded = File.realpath(requested)
        validate_profile_stat!(File.lstat(expanded), expanded)
      else
        parent = File.realpath(File.dirname(requested))
        expanded = File.join(parent, File.basename(requested))
        stat = File.lstat(parent)
        unless stat.directory? && !stat.symlink? && stat.uid == @uid && (stat.mode & 0o022).zero?
          raise UnsafePathError.new("shell profile parent must be current-user-owned and not group/world-writable: #{parent}", exit_status: 3, code: "unsafe_profile")
        end
      end
      unless expanded.start_with?(@paths.home + File::SEPARATOR)
        raise UnsafePathError.new("shell profile must remain under HOME: #{expanded}", exit_status: 3, code: "unsafe_profile")
      end
      expanded
    rescue Errno::ENOENT
      raise UnsafePathError.new("shell profile parent must already exist: #{File.dirname(expanded || path)}", exit_status: 3, code: "unsafe_profile")
    end

    def profile_configured?(path)
      return false unless File.exist?(path)

      File.open(path, File::RDONLY | nofollow_flag) do |file|
        file.flock(File::LOCK_SH)
        validate_profile_stat!(file.stat, path)
        content = read_profile(file, path)
        content.include?(PATH_MARKER) || content.lines.any? do |line|
          line.match?(%r{\A\s*(?:export\s+)?PATH=.*(?:\$HOME|~)/\.railspress/bin})
        end
      end
    rescue SystemCallError => error
      raise UnsafePathError.new("cannot inspect shell profile #{path}: #{error.message}", exit_status: 3, code: "unsafe_profile")
    end

    def append_path(path)
      flags = File::RDWR | File::CREAT | File::APPEND | nofollow_flag
      File.open(path, flags, 0o600) do |file|
        file.flock(File::LOCK_EX)
        validate_profile_stat!(file.stat, path)
        content = read_profile(file, path)
        return if content.include?(PATH_MARKER) || content.lines.any? do |line|
          line.match?(%r{\A\s*(?:export\s+)?PATH=.*(?:\$HOME|~)/\.railspress/bin})
        end

        original_size = file.stat.size
        prefix = content.empty? || content.end_with?("\n") ? "" : "\n"
        begin
          file.write(prefix + PATH_BLOCK)
          file.flush
          file.fsync
        rescue StandardError
          file.truncate(original_size)
          raise
        end
      end
    rescue SystemCallError => error
      raise UnsafePathError.new("cannot update shell profile #{path}: #{error.message}", exit_status: 3, code: "unsafe_profile")
    end

    def read_profile(file, path)
      size = file.stat.size
      if size > MAX_PROFILE_BYTES
        raise UnsafePathError.new("shell profile is unexpectedly large: #{path}", exit_status: 3, code: "unsafe_profile")
      end
      file.rewind
      file.read(MAX_PROFILE_BYTES + 1) || ""
    end

    def validate_profile_stat!(stat, path)
      unless stat.file? && stat.uid == @uid && stat.nlink == 1 && (stat.mode & 0o022).zero?
        raise UnsafePathError.new(
          "shell profile must be a current-user-owned, single-link regular file that is not group/world-writable: #{path}",
          exit_status: 3,
          code: "unsafe_profile"
        )
      end
    end

    def open_owned_directory(path)
      File.open(path, File::RDONLY | nofollow_flag) do |directory|
        stat = directory.stat
        unless stat.directory? && stat.uid == @uid
          raise UnsafePathError.new("managed directory must be current-user-owned: #{path}", exit_status: 3, code: "unsafe_path")
        end
        yield directory
      end
    end

    def path_active?
      @environment.fetch("PATH", "").split(File::PATH_SEPARATOR).include?(@paths.bin_root)
    end

    def confirm(question)
      terminal = terminal_io
      terminal.write("#{question} [y/N] ")
      terminal.flush
      answer = terminal.gets(32)
      %w[y yes].include?(answer.to_s.strip.downcase)
    ensure
      terminal.close if @terminal == :auto && terminal
    end

    def auto_interactive?
      return false if ci_environment?

      terminal_available?
    end

    def ci_environment?
      value = @environment.fetch("CI", "").strip.downcase
      !value.empty? && !%w[0 false no off].include?(value)
    end

    def terminal_available?
      unless @terminal == :auto
        return @terminal.respond_to?(:write) && @terminal.respond_to?(:gets)
      end

      File.open("/dev/tty", "r+") { |terminal| terminal.tty? }
    rescue SystemCallError
      false
    end

    def terminal_io
      unless @terminal == :auto
        return @terminal if @terminal.respond_to?(:write) && @terminal.respond_to?(:gets)
        raise UsageError.new(
          "interactive setup requires a controlling terminal; use --non-interactive or explicit setup flags for unattended installs",
          exit_status: 64,
          code: "no_terminal"
        )
      end

      File.open("/dev/tty", "r+")
    rescue SystemCallError
      raise UsageError.new(
        "interactive setup requires a controlling terminal; use --non-interactive or explicit setup flags for unattended installs",
        exit_status: 64,
        code: "no_terminal"
      )
    end

    def nofollow_flag
      File::NOFOLLOW
    end
  end
end
