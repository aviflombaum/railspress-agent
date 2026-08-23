# frozen_string_literal: true

require "openssl"
require "uri"

module RailspressAgent
  OnboardingResult = Data.define(:prime_response, :milestones)

  class Onboarding
    MILESTONES = %w[request_started exchange_succeeded stored prime_verified].freeze

    def initialize(context:, input:, token_store:, credential_reader:, http:, prime_client:)
      @context = context
      @input = input
      @token_store = token_store
      @credential_reader = credential_reader
      @http = http
      @prime_client = prime_client
      @milestones = MILESTONES.to_h { |name| [name, false] }
    end

    def call
      @token_store.with_workflow_lock { perform }
    end

    private

    def perform
      @token_store.preflight!(require_missing: true)
      bootstrap_token = TokenInput.read(@input, type: :bootstrap)
      @milestones["request_started"] = true
      response = begin
        @http.post_json(exchange_uri, bearer_token: bootstrap_token)
      ensure
        bootstrap_token = nil
      end
      exchange = parse_exchange(response)

      begin
        @token_store.write(exchange.api_token, require_missing: true)
        @milestones["stored"] = true
        stored_token = @credential_reader.read
        unless secure_equal?(stored_token, exchange.api_token)
          incomplete!("stored API token could not be verified")
        end
        prime = @prime_client.call_with_token(stored_token)
        @milestones["prime_verified"] = true
        OnboardingResult.new(prime_response: prime, milestones: @milestones.dup.freeze)
      rescue OnboardingIncompleteError
        raise
      rescue Error => error
        if error.details["published"] && stored_token_matches?(exchange.api_token)
          @milestones["stored"] = true
        end
        incomplete!("onboarding could not be completed after exchange: #{error.message}")
      ensure
        stored_token = nil
      end
    rescue NetworkError, InvalidResponseError => error
      classify_post_error!(error) if @milestones["request_started"] && !@milestones["exchange_succeeded"]
      raise
    end

    def exchange_uri
      uri = URI.parse(@context.canonical_api_base)
      uri.path = "#{uri.path.delete_suffix("/")}/agent_keys/exchange"
      uri.query = nil
      uri.fragment = nil
      uri
    end

    def parse_exchange(response)
      unknown!("bootstrap exchange returned HTTP #{response.status}") if response.status == 429 || response.status.between?(500, 599)
      if response.redirect || !response.json_media_type
        incomplete!("bootstrap exchange was intercepted or returned a non-JSON response")
      end
      if response.status == 401
        raise ApiError.new("bootstrap key was rejected, expired, used, or revoked", exit_status: 8, code: "bootstrap_rejected", details: milestone_details)
      end
      unless response.status == 201
        raise ApiError.new("bootstrap exchange returned HTTP #{response.status}", exit_status: 8, code: "api_error", details: milestone_details)
      end
      @milestones["exchange_succeeded"] = true
      incomplete!(response.json_error) unless response.valid_json?
      BootstrapResponse.new(payload: response.json)
    rescue InvalidResponseError, CredentialError => error
      incomplete!("bootstrap exchange succeeded but its token response was invalid: #{error.message}")
    end

    def classify_post_error!(error)
      status = error.details["response_status"]
      if status == 201
        @milestones["exchange_succeeded"] = true
        incomplete!("bootstrap exchange succeeded but its response could not be processed: #{error.message}")
      elsif status == 401
        raise ApiError.new(
          "bootstrap key was rejected, expired, used, or revoked",
          exit_status: 8, code: "bootstrap_rejected", details: milestone_details
        )
      elsif status && status != 429 && !status.between?(500, 599)
        raise ApiError.new("bootstrap exchange returned HTTP #{status}", exit_status: 8, code: "api_error", details: milestone_details)
      else
        unknown!(error.message)
      end
    end

    def secure_equal?(left, right)
      left.bytesize == right.bytesize && OpenSSL.fixed_length_secure_compare(left, right)
    end

    def stored_token_matches?(expected)
      stored = @credential_reader.read
      secure_equal?(stored, expected)
    rescue Error
      false
    ensure
      stored = nil
    end

    def milestone_details
      { "milestones" => @milestones.dup }
    end

    def incomplete!(message)
      raise OnboardingIncompleteError.new(message, exit_status: 10, code: "onboarding_incomplete", details: milestone_details)
    end

    def unknown!(message)
      raise ExchangeOutcomeUnknownError.new(message, exit_status: 11, code: "exchange_outcome_unknown", details: milestone_details)
    end
  end
end
