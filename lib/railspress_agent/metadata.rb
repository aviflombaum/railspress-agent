# frozen_string_literal: true

require "json"
require "securerandom"

module RailspressAgent
  module Metadata
    MAX_BYTES = 65_536
    module_function

    def read(path, expected_mode: nil)
      return nil unless File.exist?(path) || File.symlink?(path)
      stat = File.lstat(path)
      unless stat.file? && !stat.symlink? && stat.uid == Process.uid && (stat.mode & 0o077).zero? && stat.nlink == 1
        raise UnsafePathError.new("metadata must be a private current-user-owned regular file: #{path}", exit_status: 3, code: "unsafe_metadata")
      end
      raw = File.open(path, "rb") { |file| file.read(MAX_BYTES + 1) }
      if raw.bytesize > MAX_BYTES
        raise InvalidReleaseError.new("metadata exceeds safety limit: #{path}", exit_status: 4, code: "invalid_metadata")
      end
      if raw.match?(Distribution::TOKEN_SHAPE) || raw.match?(/Authorization\s*:/i)
        raise InvalidReleaseError.new("metadata contains forbidden credential material: #{path}", exit_status: 4, code: "invalid_metadata")
      end
      payload = JSON.parse(raw)
      validate!(payload, expected_mode:)
      payload
    rescue JSON::ParserError => error
      raise InvalidReleaseError.new("metadata is invalid JSON: #{error.message}", exit_status: 4, code: "invalid_metadata")
    end

    def write(path, payload)
      validate!(payload)
      encoded = JSON.pretty_generate(payload) + "\n"
      if encoded.match?(Distribution::TOKEN_SHAPE) || encoded.match?(/Authorization\s*:/i)
        raise InvalidReleaseError.new("refusing credential material in metadata", exit_status: 4, code: "invalid_metadata")
      end
      parent = File.dirname(path)
      temporary = File.join(parent, ".#{File.basename(path)}.tmp-#{Process.pid}-#{SecureRandom.hex(8)}")
      File.open(temporary, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
        file.write(encoded)
        file.flush
        file.fsync
      end
      File.chmod(0o600, temporary)
      File.rename(temporary, path)
      fsync_directory(parent)
      path
    ensure
      File.unlink(temporary) if defined?(temporary) && temporary && (File.exist?(temporary) || File.symlink?(temporary))
    end

    def validate!(payload, expected_mode: nil)
      unless payload.is_a?(Hash) && payload["schema"] == Distribution::SCHEMA_VERSION
        raise InvalidReleaseError.new("unsupported metadata schema", exit_status: 4, code: "invalid_metadata")
      end
      mode = payload["mode"]
      unless %w[release source].include?(mode) && (!expected_mode || mode == expected_mode)
        raise InvalidReleaseError.new("invalid installation mode", exit_status: 4, code: "invalid_metadata")
      end
      unless payload["repository"] == Distribution::REPOSITORY
        raise InvalidReleaseError.new("installation metadata repository mismatch", exit_status: 4, code: "invalid_metadata")
      end
      if mode == "release"
        Distribution.validate_version!(payload.fetch("active")) if payload["active"]
        Distribution.validate_version!(payload.fetch("previous")) if payload["previous"]
        Array(payload["versions"]).each { |version| Distribution.validate_version!(version) }
      elsif !payload["source"].is_a?(String) || !payload["source"].start_with?(File::SEPARATOR)
        raise InvalidReleaseError.new("source metadata requires an absolute source path", exit_status: 4, code: "invalid_metadata")
      end
      adapters = payload.fetch("adapters", {})
      unless adapters.is_a?(Hash) && (adapters.keys - Distribution::RUNTIMES).empty? && adapters.values.all? { |value| value.is_a?(String) && value.start_with?(File::SEPARATOR) }
        raise InvalidReleaseError.new("metadata contains invalid adapter ownership", exit_status: 4, code: "invalid_metadata")
      end
      payload
    rescue KeyError, UsageError => error
      raise InvalidReleaseError.new("invalid installation metadata: #{error.message}", exit_status: 4, code: "invalid_metadata")
    end

    def fsync_directory(path)
      File.open(path, File::RDONLY) { |directory| directory.fsync }
    rescue Errno::EINVAL, Errno::ENOTSUP
      nil
    end
  end
end
