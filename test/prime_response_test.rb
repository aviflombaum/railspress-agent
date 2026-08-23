# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/railspress_agent"

class PrimeResponseTest < Minitest::Test
  HOST = "https://blog.example.test/public/blog"

  def test_accepts_current_and_minimal_v1_and_preserves_additive_data
    current = RailspressAgent::PrimeResponse.new(payload: parse_json_fixture("prime_current.json"), host: HOST)
    minimal = RailspressAgent::PrimeResponse.new(payload: parse_json_fixture("prime_minimal_v1.json"), host: HOST)

    assert_equal "v1", current.version
    assert current.data.dig("future_additive_field", "accepted")
    assert_equal false, minimal.normalized_capabilities.dig("post_media", "inline_images")
    assert_nil minimal.key
    assert_equal "https://blog.example.test/railspress/api/v1/posts", minimal.resolved_endpoints.fetch("posts")
  end

  def test_false_create_is_compatible_but_unavailable
    payload = parse_json_fixture("prime_minimal_v1.json")
    payload["data"]["capabilities"]["posts"]["create"] = false
    response = RailspressAgent::PrimeResponse.new(payload:, host: HOST)
    refute response.posts_create?
  end

  def test_rejects_missing_and_wrongly_typed_baseline_values
    variants = []
    variants << ->(data) { data["version"] = "v2" }
    variants << ->(data) { data["defaults"]["post_status"] = nil }
    variants << ->(data) { data["capabilities"]["posts"]["create"] = "yes" }
    variants << ->(data) { data["endpoints"]["posts"] = 3 }

    variants.each do |mutate|
      payload = parse_json_fixture("prime_minimal_v1.json")
      mutate.call(payload.fetch("data"))
      assert_raises(RailspressAgent::IncompatibleApiError) do
        RailspressAgent::PrimeResponse.new(payload:, host: HOST)
      end
    end
  end

  def test_rejects_hostile_endpoint_values
    [
      "//evil.example/posts", "https://evil.example/posts", "javascript:alert(1)",
      "/posts?token=x", "/posts#fragment", "https://user@example.test/posts"
    ].each do |endpoint|
      payload = parse_json_fixture("prime_minimal_v1.json")
      payload["data"]["endpoints"]["posts"] = endpoint
      assert_raises(RailspressAgent::IncompatibleApiError) do
        RailspressAgent::PrimeResponse.new(payload:, host: HOST)
      end
    end
  end
end
