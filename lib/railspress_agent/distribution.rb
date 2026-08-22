# frozen_string_literal: true

module RailspressAgent
  module Distribution
    SCHEMA_VERSION = 1
    PRODUCT = "railspress-agent"
    REPOSITORY = "aviflombaum/railspress-agent"
    PUBLIC_INSTALLER_URL = "https://agents.railspress.org/install.sh"
    GITHUB_ORIGIN = "https://github.com"
    ARCHIVE_NAME = "railspress-agent.tar.gz"
    CHECKSUMS_NAME = "SHA256SUMS"
    RELEASE_MANIFEST_NAME = "release.json"
    MINIMUM_RUBY = "3.3.0"
    MINIMUM_CURL = "8.4.0"
    SUPPORTED_SYSTEMS = %w[darwin linux].freeze
    RUNTIMES = %w[codex claude].freeze
    TOKEN_SHAPE = /\brp(?:b)?_[a-z0-9_]+_[a-f0-9]{12}_[a-f0-9]{64}\b/i
    REPOSITORY_PATTERN = /\A[A-Za-z0-9](?:[A-Za-z0-9_.-]*[A-Za-z0-9])?\/[A-Za-z0-9](?:[A-Za-z0-9_.-]*[A-Za-z0-9])?\z/
    COMMIT_PATTERN = /\A[a-f0-9]{40}\z/

    module_function

    def release_tag(version)
      validate_version!(version)
      "v#{version}"
    end

    def archive_root(version)
      validate_version!(version)
      "#{PRODUCT}-#{version}"
    end

    def release_base(version, repository: REPOSITORY)
      validate_repository!(repository)
      "#{GITHUB_ORIGIN}/#{repository}/releases/download/#{release_tag(version)}"
    end

    def archive_url(version, repository: REPOSITORY)
      "#{release_base(version, repository:)}/#{ARCHIVE_NAME}"
    end

    def checksums_url(version, repository: REPOSITORY)
      "#{release_base(version, repository:)}/#{CHECKSUMS_NAME}"
    end

    def validate_version!(version)
      return version if RailspressAgent.valid_version?(version)

      raise UsageError.new("invalid semantic version: #{version.inspect}", exit_status: 64, code: "invalid_version")
    end

    def validate_repository!(repository)
      return repository if repository.is_a?(String) && repository.bytesize <= 140 && REPOSITORY_PATTERN.match?(repository) &&
        repository.split("/").none? { |component| [".", ".."].include?(component) }

      raise UsageError.new("invalid GitHub repository: #{repository.inspect}", exit_status: 64, code: "invalid_repository")
    end

    def validate_commit!(commit)
      return commit if commit.is_a?(String) && COMMIT_PATTERN.match?(commit)

      raise InvalidReleaseError.new("invalid source commit", exit_status: 4, code: "invalid_release")
    end
  end
end
