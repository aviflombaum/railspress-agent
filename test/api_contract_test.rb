# frozen_string_literal: true

require_relative "test_helper"

class ApiContractTest < Minitest::Test
  REQUIRED_PRIME_PATHS = [
    %w[data version],
    %w[data defaults post_status],
    %w[data capabilities posts create],
    %w[data endpoints prime],
    %w[data endpoints posts]
  ].freeze

  def dig_present?(payload, path)
    value = payload
    path.each do |key|
      return false unless value.is_a?(Hash) && value.key?(key)
      value = value[key]
    end
    true
  end

  def valid_v1_prime?(payload)
    REQUIRED_PRIME_PATHS.all? { |path| dig_present?(payload, path) } && payload.dig("data", "version") == "v1"
  end

  def baseline_capabilities(payload)
    capabilities = payload.dig("data", "capabilities") || {}
    {
      "posts" => capabilities.fetch("posts", {"create" => true}),
      "post_imports" => capabilities.fetch("post_imports", {"create" => false, "read" => false, "formats" => []}),
      "post_media" => capabilities.fetch("post_media", {"inline_images" => false, "header_image" => false, "gallery_images" => false}),
      "taxonomies" => capabilities.fetch("taxonomies", {"categories" => false, "tags" => false})
    }
  end

  def classify_response(status:, content_type:, body:)
    json = content_type.to_s.downcase.include?("json")
    return :html_interception if !json && (body.lstrip.start_with?("<") || status.between?(200, 399))
    return :json_api_error if json && status >= 400
    return :json_api_success if json && status.between?(200, 299)
    :unexpected_response
  end

  def test_current_and_minimal_v1_prime_contracts_are_accepted
    current = parse_json_fixture("prime_current.json")
    minimal = parse_json_fixture("prime_minimal_v1.json")

    assert valid_v1_prime?(current)
    assert valid_v1_prime?(minimal)
    assert_equal %w[html markdown plain auto], current.dig("data", "capabilities", "posts", "content_formats")
    assert_equal %w[md markdown txt zip], current.dig("data", "capabilities", "post_imports", "formats")
    assert current.dig("data", "future_additive_field", "accepted"), "unknown additive fields must be tolerated"

    fallback = baseline_capabilities(minimal)
    assert_equal false, fallback.dig("post_media", "inline_images")
    assert_equal [], fallback.dig("post_imports", "formats")
  end

  def test_removing_any_required_v1_field_is_invalid
    REQUIRED_PRIME_PATHS.each do |path|
      payload = Marshal.load(Marshal.dump(parse_json_fixture("prime_minimal_v1.json")))
      parent = path[0...-1].reduce(payload) { |value, key| value.fetch(key) }
      parent.delete(path.last)
      refute valid_v1_prime?(payload), "prime remained valid without #{path.join('.')}"
    end

    incompatible = parse_json_fixture("prime_minimal_v1.json")
    incompatible["data"]["version"] = "v2"
    refute valid_v1_prime?(incompatible)
  end

  def test_bootstrap_token_is_extracted_only_from_the_api_key_token_path
    fixture = ROOT.join("test", "fixtures", "api", "bootstrap_exchange_201.json").read
    payload = JSON.parse(fixture.sub("__RUNTIME_API_TOKEN__", api_token))

    assert_secret_equal api_token, payload.dig("data", "api_key", "token")
    refute payload.dig("data", "token")
    refute payload.dig("token")
    refute fixture.match?(TOKEN_PATTERN), "fixture must remain sanitized on disk"
  end

  def test_relative_endpoint_paths_resolve_against_manifest_host
    payload = parse_json_fixture("prime_current.json")
    host = "https://blog.example.test/public/blog"
    posts_path = payload.dig("data", "endpoints", "posts")

    resolved = URI.join(host, posts_path).to_s

    assert_equal "https://blog.example.test/custom/railspress/api/v1/posts", resolved
  end

  def test_error_and_html_interception_classification_are_distinct
    %w[401 404 422].each do |status|
      body = ROOT.join("test", "fixtures", "api", "error_#{status}.json").read
      assert_equal :json_api_error,
        classify_response(status: status.to_i, content_type: "application/json", body:)
    end

    assert_equal :html_interception,
      classify_response(status: 200, content_type: "text/html", body: "<html>Sign in</html>")
    assert_equal :html_interception,
      classify_response(status: 302, content_type: "text/html", body: "")
  end

  def test_post_fixture_models_canonical_html_signed_blobs_and_gallery_attachment_ids
    post = parse_json_fixture("post_response.json").fetch("data")

    assert_equal "html", post.fetch("content_format")
    assert_match(/<[^>]+>/, post.fetch("content"))
    assert post.dig("header_image", "signed_blob_id")
    gallery = post.fetch("gallery_images").first
    assert gallery.fetch("signed_blob_id")
    refute_equal gallery.fetch("id"), gallery.fetch("blob_id"), "gallery deletion must use attachment id, not blob id"
  end

  def test_import_fixtures_cover_accepted_and_terminal_statuses
    accepted = parse_json_fixture("import_202.json").fetch("data")
    completed = parse_json_fixture("import_completed.json").fetch("data")

    assert_includes %w[pending processing], accepted.fetch("status")
    assert_match(%r{/posts/imports/\d+\z}, accepted.fetch("status_url"))
    assert_includes %w[completed failed], completed.fetch("status")
    refute_empty completed.fetch("created_post_ids")
  end
end
