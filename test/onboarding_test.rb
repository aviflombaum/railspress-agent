# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/railspress_agent"
require "stringio"

class OnboardingTest < Minitest::Test
  ExplodingInput = Class.new do
    def binmode = self
    def read(*) = raise("stdin was read")
  end

  def test_success_orders_exchange_storage_reread_and_prime
    with_components do |context, store, reader|
      methods = []
      http = exchange_http(methods:)
      prime = Object.new
      expected_digest = Digest::SHA256.hexdigest(api_token)
      prime_payload = parse_json_fixture("prime_minimal_v1.json")
      prime.define_singleton_method(:call_with_token) do |token|
        methods << :prime
        raise "wrong token" unless Digest::SHA256.hexdigest(token) == expected_digest
        RailspressAgent::PrimeResponse.new(payload: prime_payload, host: context.canonical_host)
      end
      result = RailspressAgent::Onboarding.new(
        context:, input: StringIO.new("#{bootstrap_token}\n"), token_store: store,
        credential_reader: reader, http:, prime_client: prime
      ).call

      assert_equal [:post, :prime], methods
      assert result.milestones.values.all?
      assert_secret_equal api_token, Pathname(context.canonical_token_path).read.strip
    end
  end

  def test_existing_destination_refuses_before_stdin_or_network
    with_components do |context, store, reader|
      store.write(api_token)
      http = RailspressAgent::HttpClient.new(transport: ->(**) { flunk("network was used") })
      error = assert_raises(RailspressAgent::TokenExistsError) do
        RailspressAgent::Onboarding.new(
          context:, input: ExplodingInput.new, token_store: store,
          credential_reader: reader, http:, prime_client: Object.new
        ).call
      end
      assert_equal "token_exists", error.code
    end
  end

  def test_network_failure_after_post_is_unknown_and_not_retried
    with_components do |context, store, reader|
      calls = 0
      http = RailspressAgent::HttpClient.new(transport: lambda do |**|
        calls += 1
        raise Net::ReadTimeout
      end)
      error = assert_raises(RailspressAgent::ExchangeOutcomeUnknownError) do
        RailspressAgent::Onboarding.new(
          context:, input: StringIO.new(bootstrap_token), token_store: store,
          credential_reader: reader, http:, prime_client: Object.new
        ).call
      end
      assert_equal 1, calls
      assert_equal true, error.details.dig("milestones", "request_started")
      assert_equal false, error.details.dig("milestones", "stored")
    end
  end

  def test_prime_failure_retains_stored_token_and_reports_milestones
    with_components do |context, store, reader|
      http = exchange_http
      prime = Object.new
      prime.define_singleton_method(:call_with_token) do |_token|
        raise RailspressAgent::ApiError.new("prime failed", exit_status: 8, code: "api_error")
      end
      error = assert_raises(RailspressAgent::OnboardingIncompleteError) do
        RailspressAgent::Onboarding.new(
          context:, input: StringIO.new(bootstrap_token), token_store: store,
          credential_reader: reader, http:, prime_client: prime
        ).call
      end
      assert Pathname(context.canonical_token_path).exist?
      assert_equal true, error.details.dig("milestones", "stored")
      assert_equal false, error.details.dig("milestones", "prime_verified")
    end
  end

  def test_rate_limit_and_server_error_are_unknown_outcomes
    [429, 503].each do |status|
      with_components do |context, store, reader|
        calls = 0
        http = RailspressAgent::HttpClient.new(transport: lambda do |**|
          calls += 1
          { status:, content_type: "application/json", body: "{}" }
        end)
        error = assert_raises(RailspressAgent::ExchangeOutcomeUnknownError) do
          RailspressAgent::Onboarding.new(
            context:, input: StringIO.new(bootstrap_token), token_store: store,
            credential_reader: reader, http:, prime_client: Object.new
          ).call
        end
        assert_equal 1, calls
        assert_equal 11, error.exit_status
      end
    end
  end

  def test_malformed_rate_limit_and_server_error_responses_are_unknown_outcomes
    [429, 503].each do |status|
      with_components do |context, store, reader|
        http = RailspressAgent::HttpClient.new(transport: ->(**) {
          { status:, content_type: "application/json", body: "{" }
        })
        error = assert_raises(RailspressAgent::ExchangeOutcomeUnknownError) do
          RailspressAgent::Onboarding.new(
            context:, input: StringIO.new(bootstrap_token), token_store: store,
            credential_reader: reader, http:, prime_client: Object.new
          ).call
        end
        assert_equal true, error.details.dig("milestones", "request_started")
        assert_equal false, error.details.dig("milestones", "exchange_succeeded")
      end
    end
  end

  def test_malformed_created_response_reports_exchange_success_and_incomplete_onboarding
    with_components do |context, store, reader|
      http = RailspressAgent::HttpClient.new(transport: ->(**) {
        { status: 201, content_type: "application/json", body: "{" }
      })
      error = assert_raises(RailspressAgent::OnboardingIncompleteError) do
        RailspressAgent::Onboarding.new(
          context:, input: StringIO.new(bootstrap_token), token_store: store,
          credential_reader: reader, http:, prime_client: Object.new
        ).call
      end
      assert_equal true, error.details.dig("milestones", "request_started")
      assert_equal true, error.details.dig("milestones", "exchange_succeeded")
      assert_equal false, error.details.dig("milestones", "stored")
    end
  end

  def test_definitive_401_does_not_store_a_token
    with_components do |context, store, reader|
      http = RailspressAgent::HttpClient.new(transport: ->(**) {
        { status: 401, content_type: "application/json", body: "{}" }
      })
      error = assert_raises(RailspressAgent::ApiError) do
        RailspressAgent::Onboarding.new(
          context:, input: StringIO.new(bootstrap_token), token_store: store,
          credential_reader: reader, http:, prime_client: Object.new
        ).call
      end
      assert_equal "bootstrap_rejected", error.code
      refute Pathname(context.canonical_token_path).exist?
    end
  end

  def test_definitive_401_remains_rejected_when_its_json_body_is_malformed
    with_components do |context, store, reader|
      http = RailspressAgent::HttpClient.new(transport: ->(**) {
        { status: 401, content_type: "application/json", body: "{" }
      })
      error = assert_raises(RailspressAgent::ApiError) do
        RailspressAgent::Onboarding.new(
          context:, input: StringIO.new(bootstrap_token), token_store: store,
          credential_reader: reader, http:, prime_client: Object.new
        ).call
      end
      assert_equal "bootstrap_rejected", error.code
      assert_equal true, error.details.dig("milestones", "request_started")
      refute Pathname(context.canonical_token_path).exist?
    end
  end

  def test_storage_failure_after_201_is_incomplete_and_loses_no_secret_to_error
    with_components do |context, store, reader|
      failing_store = Object.new
      failing_store.define_singleton_method(:with_workflow_lock) { |&block| block.call }
      failing_store.define_singleton_method(:preflight!) { |require_missing:| require_missing }
      failing_store.define_singleton_method(:write) do |_token, require_missing:|
        raise RailspressAgent::Error.new("injected storage failure", exit_status: 4, code: "token_write_failed") if require_missing
      end
      error = assert_raises(RailspressAgent::OnboardingIncompleteError) do
        RailspressAgent::Onboarding.new(
          context:, input: StringIO.new(bootstrap_token), token_store: failing_store,
          credential_reader: reader, http: exchange_http, prime_client: Object.new
        ).call
      end
      assert_equal true, error.details.dig("milestones", "exchange_succeeded")
      assert_equal false, error.details.dig("milestones", "stored")
      refute_match TOKEN_PATTERN, error.message
      refute Pathname(context.canonical_token_path).exist?
    end
  end

  def test_late_storage_failure_reports_that_the_published_token_exists
    with_components do |context, store, reader|
      store.define_singleton_method(:fsync_directory) { |_path| raise Errno::EIO }

      error = assert_raises(RailspressAgent::OnboardingIncompleteError) do
        RailspressAgent::Onboarding.new(
          context:, input: StringIO.new(bootstrap_token), token_store: store,
          credential_reader: reader, http: exchange_http, prime_client: Object.new
        ).call
      end

      assert_equal true, error.details.dig("milestones", "exchange_succeeded")
      assert_equal true, error.details.dig("milestones", "stored")
      assert_secret_equal api_token, Pathname(context.canonical_token_path).read.strip
    end
  end

  private

  def with_components
    with_isolated_home do |home|
      project = home.join("project").tap(&:mkpath)
      write_manifest(project)
      validation = RailspressAgent::ProjectConfig.validate(project.to_s, environment: sanitized_environment(home:))
      context = validation.context
      store = RailspressAgent::TokenStore.new(destination: context.canonical_token_path, home: context.home)
      reader = RailspressAgent::CredentialReader.new(context:)
      yield context, store, reader
    end
  end

  def exchange_http(methods: nil)
    RailspressAgent::HttpClient.new(transport: lambda do |method:, **|
      methods << method if methods
      body = ROOT.join("test/fixtures/api/bootstrap_exchange_201.json").read.sub("__RUNTIME_API_TOKEN__", api_token)
      { status: 201, content_type: "application/json", body: }
    end)
  end
end
