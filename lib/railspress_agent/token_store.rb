# frozen_string_literal: true

require "securerandom"
require "digest"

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
      @lock_root = File.join(@managed_root, "locks")
      unsafe!("destination must be a file under #{@token_root}") unless @destination.start_with?(@token_root + File::SEPARATOR)
    rescue SystemCallError => error
      raise UnsafePathError.new("cannot resolve HOME: #{error.message}", exit_status: 3, code: "unsafe_token_path")
    end

    def with_workflow_lock
      with_private_umask do
        ensure_safe_directory(@lock_root)
        flags = File::RDWR | File::CREAT
        flags |= File::NOFOLLOW if defined?(File::NOFOLLOW)
        File.open(workflow_lock_path, flags, 0o600) do |lock|
          validate_lock!(lock)
          lock.flock(File::LOCK_EX)
          yield
        end
      end
    rescue Error
      raise
    rescue SystemCallError => error
      write_failure!("cannot lock token destination #{@destination}: #{error.message}")
    end

    def preflight!(require_missing: false)
      with_private_umask do
        ensure_safe_directory(File.dirname(@destination))
        validate_destination!(require_missing:)
        probe = temporary_path("probe")
        File.open(probe, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |file| file.flush; file.fsync }
        File.unlink(probe)
      end
      true
    rescue Error
      raise
    rescue SystemCallError => error
      write_failure!("cannot prepare token destination #{@destination}: #{error.message}")
    ensure
      cleanup(probe) if defined?(probe)
    end

    def write(token, require_missing: false)
      TokenInput.validate(token, type: :api)
      published = false
      with_private_umask do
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
          published = true
          File.unlink(temporary)
        else
          File.rename(temporary, @destination)
          published = true
        end
        fsync_directory(File.dirname(@destination))
      end
      @destination
    rescue Errno::EEXIST
      raise TokenExistsError.new("token destination already exists: #{@destination}", exit_status: 5, code: "token_exists")
    rescue Error
      raise
    rescue SystemCallError => error
      write_failure!("cannot store token at #{@destination}: #{error.message}", published:)
    ensure
      cleanup(temporary) if defined?(temporary)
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

    def workflow_lock_path
      digest = Digest::SHA256.hexdigest(@destination)
      File.join(@lock_root, "#{digest}.lock")
    end

    def validate_lock!(lock)
      path_stat = File.lstat(workflow_lock_path)
      file_stat = lock.stat
      unsafe!("workflow lock is not a regular file: #{workflow_lock_path}") unless path_stat.file? && file_stat.file?
      unsafe!("workflow lock is not owned by the current user: #{workflow_lock_path}") unless file_stat.uid == @uid
      unsafe!("workflow lock must be owner-only: #{workflow_lock_path}") unless (file_stat.mode & 0o777) == 0o600
      unsafe!("workflow lock has multiple hard links: #{workflow_lock_path}") unless file_stat.nlink == 1
      unsafe!("workflow lock changed while opening: #{workflow_lock_path}") unless path_stat.dev == file_stat.dev && path_stat.ino == file_stat.ino
    end

    def with_private_umask
      previous = File.umask(0o077)
      yield
    ensure
      File.umask(previous) if previous
    end

    def cleanup(path)
      File.unlink(path) if path && (File.exist?(path) || File.symlink?(path))
    rescue SystemCallError
      nil
    end

    def fsync_directory(path)
      File.open(path, File::RDONLY) { |directory| directory.fsync }
    rescue Errno::EINVAL, Errno::ENOTSUP
      nil
    end

    def unsafe!(message)
      raise UnsafePathError.new(message, exit_status: 3, code: "unsafe_token_path")
    end

    def write_failure!(message, published: false)
      details = published ? { "published" => true } : {}
      raise Error.new(message, exit_status: 4, code: "token_write_failed", details:)
    end
  end
end
