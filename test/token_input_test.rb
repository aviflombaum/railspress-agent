# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/railspress_agent"
require "stringio"

class TokenInputTest < Minitest::Test
  def test_reads_exact_api_and_bootstrap_tokens
    assert_secret_equal api_token, RailspressAgent::TokenInput.read(StringIO.new("#{api_token}\n"), type: :api)
    assert_secret_equal bootstrap_token, RailspressAgent::TokenInput.read(StringIO.new(bootstrap_token), type: :bootstrap)
  end

  def test_rejects_wrong_type_and_malformed_input_without_secret_messages
    inputs = ["", "\n", "x\0y", "one\ntwo\n", "#{api_token}\r\n", "x" * 4_097]
    inputs.each do |input|
      error = assert_raises(RailspressAgent::Error) do
        RailspressAgent::TokenInput.read(StringIO.new(input), type: :api)
      end
      assert_equal 2, error.exit_status
      refute_match TOKEN_PATTERN, error.message
    end

    error = assert_raises(RailspressAgent::InvalidBootstrapError) do
      RailspressAgent::TokenInput.read(StringIO.new("#{api_token}\n"), type: :bootstrap)
    end
    assert_equal "invalid_bootstrap_input", error.code
    assert_match(/only a one-time bootstrap/i, error.message)
  end
end
