# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/railspress_agent"

class BootstrapResponseTest < Minitest::Test
  def test_extracts_only_the_canonical_token_path_and_redacts_inspection
    payload = JSON.parse(ROOT.join("test/fixtures/api/bootstrap_exchange_201.json").read.sub("__RUNTIME_API_TOKEN__", api_token))
    response = RailspressAgent::BootstrapResponse.new(payload:)
    assert_secret_equal api_token, response.api_token
    assert_equal "#<RailspressAgent::BootstrapResponse api_token=[REDACTED]>", response.inspect
  end

  def test_rejects_alternative_or_invalid_token_paths
    [{ "data" => { "token" => api_token } }, { "data" => { "api_key" => { "token" => bootstrap_token } } }].each do |payload|
      error = assert_raises(RailspressAgent::Error) do
        RailspressAgent::BootstrapResponse.new(payload:)
      end
      refute_match TOKEN_PATTERN, error.message
    end
  end

  def test_rejects_non_object_response_nesting_with_typed_errors
    [
      { "data" => nil },
      { "data" => [] },
      { "data" => "wrong" },
      { "data" => { "api_key" => nil } },
      { "data" => { "api_key" => [] } },
      { "data" => { "api_key" => "wrong" } }
    ].each do |payload|
      error = assert_raises(RailspressAgent::InvalidResponseError) do
        RailspressAgent::BootstrapResponse.new(payload:)
      end
      assert_equal "invalid_response", error.code
      refute_match TOKEN_PATTERN, error.message
    end
  end
end
