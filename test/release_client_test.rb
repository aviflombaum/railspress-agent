# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/railspress_agent"
require "net/http"

class ReleaseClientTest < Minitest::Test
  Distribution = RailspressAgent::Distribution

  class FakeClient < RailspressAgent::ReleaseClient
    attr_reader :requests

    def initialize(responses, **options)
      super(**options)
      @responses = responses.dup
      @requests = []
    end

    private

    def perform_request(uri, request, output: nil, max_bytes: nil)
      @requests << [uri, request]
      result = @responses.shift || raise("unexpected request: #{uri}")
      raise result if result.is_a?(Exception)
      if output && result.is_a?(Net::HTTPSuccess)
        validate_content_length!(result["content-length"], max_bytes)
        body = result.body.to_s
        if body.bytesize > max_bytes
          raise RailspressAgent::NetworkError.new("release download exceeded safety limit", exit_status: 6, code: "download_too_large")
        end
        output.write(body)
      end
      result
    end
  end

  def test_resolve_latest_follows_only_a_stable_pinned_repository_tag
    redirect = response(Net::HTTPFound, location: "/example/agent/releases/tag/v1.2.3")
    client = FakeClient.new([redirect, response(Net::HTTPOK)], repository: "example/agent")

    assert_equal "1.2.3", client.resolve_latest
    assert_equal [Net::HTTP::Head, Net::HTTP::Head], client.requests.map { |_, request| request.class }
    assert_equal "https://github.com/example/agent/releases/tag/v1.2.3", client.requests.last.first.to_s
  end

  def test_resolve_latest_rejects_prerelease_or_another_repository
    prerelease = FakeClient.new([
      response(Net::HTTPFound, location: "/example/agent/releases/tag/v1.2.3-rc.1"),
      response(Net::HTTPOK)
    ], repository: "example/agent")
    assert_error("invalid_latest") { prerelease.resolve_latest }

    other = FakeClient.new([
      response(Net::HTTPFound, location: "https://github.com/attacker/repo/releases/tag/v1.2.3")
    ], repository: "example/agent")
    assert_error("unsafe_redirect") { other.resolve_latest }
  end

  def test_request_rejects_insecure_or_ambiguous_release_urls_before_io
    client = FakeClient.new([], repository: "example/agent")
    [
      "http://github.com/example/agent/releases/latest",
      "https://attacker.example/example/agent/releases/latest",
      "https://github.com:444/example/agent/releases/latest",
      "https://user@github.com/example/agent/releases/latest",
      "https://github.com/example/agent/releases/latest#fragment",
      "https://github.com/other/repo/releases/latest"
    ].each do |url|
      assert_error("unsafe_redirect") { client.send(:request, URI(url), method: :head) }
    end
    assert_empty client.requests
  end

  def test_request_rejects_missing_location_and_excessive_redirects
    missing = FakeClient.new([response(Net::HTTPFound)], repository: "example/agent")
    assert_error("unsafe_redirect") do
      missing.send(:request, URI("https://github.com/example/agent/releases/latest"), method: :head)
    end

    redirects = Array.new(RailspressAgent::ReleaseClient::MAX_REDIRECTS + 1) do
      response(Net::HTTPFound, location: "/example/agent/releases/latest")
    end
    looping = FakeClient.new(redirects, repository: "example/agent")
    assert_error("unsafe_redirect") do
      looping.send(:request, URI("https://github.com/example/agent/releases/latest"), method: :head)
    end
    assert_equal RailspressAgent::ReleaseClient::MAX_REDIRECTS + 1, looping.requests.length
  end

  def test_request_wraps_transport_errors_without_network_access
    client = FakeClient.new([SocketError.new("offline")], repository: "example/agent")
    error = assert_error("network_error") do
      client.send(:request, URI("https://github.com/example/agent/releases/latest"), method: :head)
    end
    assert_match(/release request failed/, error.message)
  end

  def test_download_uses_custom_repository_and_accepts_only_exact_checksum_contract
    Dir.mktmpdir("railspress-download-") do |directory|
      archive_body = "verified release bytes"
      digest = Digest::SHA256.hexdigest(archive_body)
      client = FakeClient.new([
        response(Net::HTTPOK, body: archive_body),
        response(Net::HTTPOK, body: "#{digest}  #{Distribution::ARCHIVE_NAME}\n")
      ], repository: "example/agent")

      result = client.download("1.2.3", directory)

      assert_equal digest, result.fetch(:sha256)
      assert_equal archive_body, File.binread(result.fetch(:archive))
      assert_equal [
        Distribution.archive_url("1.2.3", repository: "example/agent"),
        Distribution.checksums_url("1.2.3", repository: "example/agent")
      ], client.requests.map { |uri, _| uri.to_s }
      assert client.requests.all? { |_, request| request.is_a?(Net::HTTP::Get) }
    end
  end

  def test_download_failure_removes_only_artifacts_created_by_the_attempt
    Dir.mktmpdir("railspress-download-") do |directory|
      archive_body = "partial release"
      client = FakeClient.new([
        response(Net::HTTPOK, body: archive_body),
        response(Net::HTTPInternalServerError)
      ], repository: "example/agent")

      assert_error("download_failed") { client.download("1.2.3", directory) }
      refute File.exist?(File.join(directory, Distribution::ARCHIVE_NAME))
      refute File.exist?(File.join(directory, Distribution::CHECKSUMS_NAME))
    end
  end

  def test_download_rejects_malformed_or_mismatched_checksums_and_cleans_up
    ["not a checksum\n", "#{"0" * 64} *#{Distribution::ARCHIVE_NAME}\n", "#{"0" * 64}  other.tar.gz\n"].each do |checksum|
      Dir.mktmpdir("railspress-download-") do |directory|
        client = FakeClient.new([
          response(Net::HTTPOK, body: "archive"),
          response(Net::HTTPOK, body: checksum)
        ], repository: "example/agent")

        error = assert_raises(RailspressAgent::InvalidReleaseError) { client.download("1.2.3", directory) }
        assert_includes %w[invalid_checksum checksum_mismatch], error.code
        refute File.exist?(File.join(directory, Distribution::ARCHIVE_NAME))
        refute File.exist?(File.join(directory, Distribution::CHECKSUMS_NAME))
      end
    end
  end

  def test_download_refuses_existing_targets_and_declared_oversized_content
    Dir.mktmpdir("railspress-download-") do |directory|
      destination = File.join(directory, Distribution::ARCHIVE_NAME)
      File.write(destination, "keep")
      conflict = FakeClient.new([response(Net::HTTPOK, body: "replacement")], repository: "example/agent")
      assert_error("download_conflict") do
        conflict.send(:download_to, URI(Distribution.archive_url("1.2.3", repository: "example/agent")), destination,
          max_bytes: RailspressAgent::ReleaseClient::MAX_ARCHIVE_BYTES)
      end
      assert_equal "keep", File.read(destination)

      oversized = FakeClient.new([
        response(Net::HTTPOK, body: "small", headers: { "content-length" => (RailspressAgent::ReleaseClient::MAX_CHECKSUM_BYTES + 1).to_s })
      ], repository: "example/agent")
      assert_error("download_too_large") do
        oversized.send(:download_to, URI(Distribution.checksums_url("1.2.3", repository: "example/agent")),
          File.join(directory, Distribution::CHECKSUMS_NAME), max_bytes: RailspressAgent::ReleaseClient::MAX_CHECKSUM_BYTES)
      end
    end
  end

  private

  def response(klass, body: "", location: nil, headers: {})
    code, message = {
      Net::HTTPOK => ["200", "OK"],
      Net::HTTPFound => ["302", "Found"],
      Net::HTTPInternalServerError => ["500", "Internal Server Error"]
    }.fetch(klass)
    response = klass.new("1.1", code, message)
    response.instance_variable_set(:@body, body)
    response.instance_variable_set(:@read, true)
    response["location"] = location if location
    headers.each { |key, value| response[key] = value }
    response
  end

  def assert_error(code)
    error = assert_raises(RailspressAgent::Error) { yield }
    assert_equal code, error.code
    error
  end
end
