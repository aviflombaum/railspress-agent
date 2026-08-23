# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/railspress_agent"

class PrimeClientTest < Minitest::Test
  Context = Data.define(:canonical_api_base, :canonical_host)

  def test_calls_custom_mount_prime_with_injected_transport
    seen = nil
    http = RailspressAgent::HttpClient.new(transport: lambda do |method:, uri:, bearer_token:|
      seen = [method, uri.to_s, Digest::SHA256.hexdigest(bearer_token)]
      { status: 200, content_type: "application/json; charset=utf-8", body: JSON.generate(parse_json_fixture("prime_minimal_v1.json")) }
    end)
    context = Context.new(canonical_api_base: "https://blog.example.test/custom/api/v1", canonical_host: "https://blog.example.test")
    client = RailspressAgent::PrimeClient.new(context:, http:)

    response = client.call_with_token(api_token)

    assert_equal "v1", response.version
    assert_equal [:get, "https://blog.example.test/custom/api/v1/prime", Digest::SHA256.hexdigest(api_token)], seen
  end

  def test_classifies_redirect_non_json_auth_and_server_failures
    cases = [
      [{ status: 302, content_type: "text/html", body: "" }, "api_interception"],
      [{ status: 200, content_type: "text/html", body: "<html>" }, "api_interception"],
      [{ status: 401, content_type: "application/json", body: "{}" }, "authentication_failed"],
      [{ status: 503, content_type: "application/json", body: "{}" }, "api_server_error"]
    ]
    cases.each do |raw, code|
      http = RailspressAgent::HttpClient.new(transport: ->(**) { raw })
      context = Context.new(canonical_api_base: "https://blog.example.test/api/v1", canonical_host: "https://blog.example.test")
      error = assert_raises(RailspressAgent::ApiError) do
        RailspressAgent::PrimeClient.new(context:, http:).call_with_token(api_token)
      end
      assert_equal code, error.code
    end
  end
end
