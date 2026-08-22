# frozen_string_literal: true

require "digest"
require "fileutils"
require "net/http"
require "openssl"
require "tempfile"
require "uri"

module RailspressAgent
  class ReleaseClient
    MAX_REDIRECTS = 5
    MAX_ARCHIVE_BYTES = 70 * 1024 * 1024
    MAX_CHECKSUM_BYTES = 4 * 1024
    ALLOWED_DOWNLOAD_HOSTS = %w[github.com release-assets.githubusercontent.com].freeze

    def initialize(repository: Distribution::REPOSITORY)
      @repository = Distribution.validate_repository!(repository)
    end

    def resolve_latest
      response, final_uri = request(URI("https://github.com/#{@repository}/releases/latest"), method: :head)
      unless response.is_a?(Net::HTTPSuccess)
        raise NetworkError.new("cannot resolve latest release: HTTP #{response.code}", exit_status: 6, code: "release_unavailable")
      end
      match = final_uri.to_s.match(%r{\Ahttps://github\.com/#{Regexp.escape(@repository)}/releases/tag/v([^/?#]+)\z})
      version = match && match[1]
      unless version && RailspressAgent.stable_version?(version)
        raise NetworkError.new("latest release did not resolve to a stable semantic version", exit_status: 6, code: "invalid_latest")
      end
      version
    end

    def download(version, directory)
      Distribution.validate_version!(version)
      FileUtils.mkdir_p(directory)
      archive = File.join(directory, Distribution::ARCHIVE_NAME)
      checksums = File.join(directory, Distribution::CHECKSUMS_NAME)
      created = []
      download_to(URI(Distribution.archive_url(version, repository: @repository)), archive, max_bytes: MAX_ARCHIVE_BYTES)
      created << archive
      download_to(URI(Distribution.checksums_url(version, repository: @repository)), checksums, max_bytes: MAX_CHECKSUM_BYTES)
      created << checksums
      expected = parse_checksums(File.read(checksums, 4097))
      actual = Digest::SHA256.file(archive).hexdigest
      unless expected == actual
        raise InvalidReleaseError.new("downloaded release checksum mismatch", exit_status: 4, code: "checksum_mismatch")
      end
      { archive:, checksums:, sha256: actual, version: }
    rescue StandardError
      created&.each { |path| File.unlink(path) if File.file?(path) && !File.symlink?(path) }
      raise
    end

    def parse_checksums(content)
      match = content.match(/\A([a-f0-9]{64})  #{Regexp.escape(Distribution::ARCHIVE_NAME)}\n?\z/)
      raise InvalidReleaseError.new("invalid SHA256SUMS format", exit_status: 4, code: "invalid_checksum") unless match
      match[1]
    end

    private

    def download_to(uri, destination, max_bytes:)
      FileUtils.mkdir_p(File.dirname(destination))
      if File.exist?(destination) || File.symlink?(destination)
        raise ConflictError.new("refusing to replace existing download: #{destination}", exit_status: 3, code: "download_conflict")
      end
      Tempfile.create([".railspress-download-", ".tmp"], File.dirname(destination), mode: 0o600) do |file|
        file.binmode
        response, = request(uri, method: :get, output: file, max_bytes:)
        unless response.is_a?(Net::HTTPSuccess)
          raise NetworkError.new("release download failed: HTTP #{response.code}", exit_status: 6, code: "download_failed")
        end
        file.flush
        file.fsync
        begin
          File.link(file.path, destination)
        rescue Errno::EEXIST
          raise ConflictError.new("refusing to replace existing download: #{destination}", exit_status: 3, code: "download_conflict")
        end
      end
      destination
    end

    def request(uri, method:, redirects: 0, output: nil, max_bytes: nil)
      host = uri.host&.downcase
      github_path = "/#{@repository}/releases/"
      if uri.scheme != "https" || !ALLOWED_DOWNLOAD_HOSTS.include?(host) || uri.userinfo || uri.port != 443 || uri.fragment ||
          (host == "github.com" && !uri.path.start_with?(github_path))
        raise NetworkError.new("refusing unexpected release URL: #{uri}", exit_status: 6, code: "unsafe_redirect")
      end
      raise NetworkError.new("too many release redirects", exit_status: 6, code: "unsafe_redirect") if redirects > MAX_REDIRECTS
      request_class = method == :head ? Net::HTTP::Head : Net::HTTP::Get
      response = perform_request(
        uri,
        request_class.new(uri.request_uri, { "User-Agent" => "railspress-agent/#{VERSION}" }),
        output:,
        max_bytes:
      )
      if response.is_a?(Net::HTTPRedirection)
        location = response["location"] || raise(NetworkError.new("release redirect omitted Location", exit_status: 6, code: "unsafe_redirect"))
        next_uri = URI.join(uri, location)
        return request(next_uri, method:, redirects: redirects + 1, output:, max_bytes:)
      end
      [response, uri]
    rescue URI::InvalidURIError, SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError => error
      raise NetworkError.new("release request failed: #{error.message}", exit_status: 6, code: "network_error")
    end

    def perform_request(uri, request, output: nil, max_bytes: nil)
      Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 30) do |http|
        http.request(request) do |response|
          if output && response.is_a?(Net::HTTPSuccess)
            validate_content_length!(response["content-length"], max_bytes)
            bytes = 0
            response.read_body do |chunk|
              bytes += chunk.bytesize
              if bytes > max_bytes
                raise NetworkError.new("release download exceeded safety limit", exit_status: 6, code: "download_too_large")
              end
              output.write(chunk)
            end
          end
          response
        end
      end
    end

    def validate_content_length!(content_length, max_bytes)
      return unless content_length
      unless content_length.match?(/\A\d+\z/) && content_length.to_i <= max_bytes
        raise NetworkError.new("release download exceeded safety limit", exit_status: 6, code: "download_too_large")
      end
    end
  end
end
