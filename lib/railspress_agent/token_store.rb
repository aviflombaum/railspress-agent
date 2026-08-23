# frozen_string_literal: true

require "securerandom"

module RailspressAgent
  class TokenStore
    attr_reader :destination

    def initialize(destination:, home:, uid: Process.uid)
      @home_argument = File.expand_path(home.to_s)
      @home = File.realpath(@home_argument)
      @uid = uid
      @destination = expand_destination(destination.to_s)
      @managed_root = File.join(@home, ".railspress")
      @token_root = File.join(@managed_root, "tokens")
      unsafe!("destination must be a file under #{@token_root}") unless @destination.start_with?(@token_root + File::SEPARATOR)
    rescue SystemCallError => error
      raise UnsafePathError.new("cannot resolve HOME: #{error.message}", exit_status: 3, code: "unsafe_token_path")
    end

    def preflight!(require_missing: false)
      File.umask(0o077)
      ensure_safe_directory(File.dirname(@destination))
      validate_destination!(require_missing:)
      probe = temporary_path("probe")
      File.open(probe, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |file| file.flush; file.fsync }
      File.unlink(probe)
      true
    rescue Error
      raise
    rescue SystemCallError => error
      write_failure!("cannot prepare token destination #{@destination}: #{error.message}")
    ensure
      File.unlink(probe) if defined?(probe) && probe && (File.exist?(probe) || File.symlink?(probe))
    end

    def write(token, require_missing: false)
      TokenInput.validate(token, type: :api)
      File.umask(0o077)
      ensure_safe_directory(File.dirname(@destination))
      validate_destination!(require_missing:)
      temporary = temporary_path("tmp")

      File.open(temporary, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
        file.write(token)
        file.write("\n")
        file.flush
        file.fsync
      end
      File.chmod(0o600, temporary)
      if require_missing
        File.link(temporary, @destination)
        File.unlink(temporary)
      else
        File.rename(temporary, @destination)
      end
      fsync_directory(File.dirname(@destination))
      @destination
    rescue Errno::EEXIST
      raise TokenExistsError.new("token destination already exists: #{@destination}", exit_status: 5, code: "token_exists")
    rescue Error
      raise
    rescue SystemCallError => error
      write_failure!("cannot store token at #{@destination}: #{error.message}")
    ensure
      File.unlink(temporary) if defined?(temporary) && temporary && (File.exist?(temporary) || File.symlink?(temporary))
    end

    private

    def expand_destination(argument)
      expanded = if argument == "$HOME"
        @home
      elsif argument.start_with?("$HOME/")
        File.join(@home, argument.delete_prefix("$HOME/"))
      elsif argument == @home_argument
        @home
      elsif argument.start_with?(@home_argument + File::SEPARATOR)
        File.join(@home, argument.delete_prefix(@home_argument + File::SEPARATOR))
      else
        argument
      end
      unsafe!("destination must be an absolute path") unless expanded.start_with?(File::SEPARATOR)
      File.expand_path(expanded)
    end

    def ensure_safe_directory(path)
      current = File::SEPARATOR
      path.split(File::SEPARATOR).reject(&:empty?).each do |component|
        current = File.join(current, component)
        begin
          stat = File.lstat(current)
          unsafe!("unsafe symlink in destination path: #{current}") if stat.symlink?
          unsafe!("destination parent is not a directory: #{current}") unless stat.directory?
        rescue Errno::ENOENT
          Dir.mkdir(current, 0o700)
          stat = File.lstat(current)
        end
        next unless current == @managed_root || current.start_with?(@managed_root + File::SEPARATOR)
        unsafe!("destination directory is not owned by the current user: #{current}") unless stat.uid == @uid
        write_failure!("destination directory is not owner-writable: #{current}") if (stat.mode & 0o200).zero?
        File.chmod(0o700, current) unless (stat.mode & 0o777) == 0o700
      end
    end

    def validate_destination!(require_missing:)
      stat = File.lstat(@destination)
      if require_missing
        raise TokenExistsError.new("token destination already exists: #{@destination}", exit_status: 5, code: "token_exists")
      end
      unsafe!("refusing symlink destination: #{@destination}") if stat.symlink?
      unsafe!("destination is not a regular file: #{@destination}") unless stat.file?
      unsafe!("destination is not owned by the current user: #{@destination}") unless stat.uid == @uid
      unsafe!("destination has multiple hard links: #{@destination}") unless stat.nlink == 1
    rescue Errno::ENOENT
      nil
    end

    def temporary_path(kind)
      File.join(File.dirname(@destination), ".#{File.basename(@destination)}.#{kind}-#{Process.pid}-#{SecureRandom.hex(8)}")
    end

    def fsync_directory(path)
      File.open(path, File::RDONLY) { |directory| directory.fsync }
    rescue Errno::EINVAL, Errno::ENOTSUP
      nil
    end

    def unsafe!(message)
      raise UnsafePathError.new(message, exit_status: 3, code: "unsafe_token_path")
    end

    def write_failure!(message)
      raise Error.new(message, exit_status: 4, code: "token_write_failed")
    end
  end
end
