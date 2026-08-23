# frozen_string_literal: true

require "uri"

module RailspressAgent
  class PrimeClient
    def initialize(context:, http:, credential_reader: nil)
      @context = context
      @http = http
      @credential_reader = credential_reader
    end

    def call
      raise CredentialError.new("credential reader is required", exit_status: 2, code: "invalid_credential") unless @credential_reader
      call_with_token(@credential_reader.read)
    end

    def call_with_token(token)
      TokenInput.validate(token, type: :api)
      response = @http.get_json(prime_uri, bearer_token: token)
      classify!(response)
      PrimeResponse.new(payload: response.json, host: @context.canonical_host)
    end

    private

    def prime_uri
      uri = URI.parse(@context.canonical_api_base)
      uri.path = "#{uri.path.delete_suffix("/")}/prime"
      uri.query = nil
      uri.fragment = nil
      uri
    end

    def classify!(response)
      if response.redirect
        api_error!("API redirect refused; check browser authentication and mount configuration", "api_interception")
      end
      unless response.json_media_type
        api_error!("API returned a non-JSON response; check browser authentication and mount configuration", "api_interception")
      end
      if response.status == 200
        unless response.valid_json?
          raise InvalidResponseError.new(response.json_error, exit_status: 2, code: "invalid_response")
        end
        return if response.json.is_a?(Hash)
        raise InvalidResponseError.new("API success response must be a JSON object", exit_status: 2, code: "invalid_response")
      end

      code, message = case response.status
      when 401 then ["authentication_failed", "API credential is invalid, expired, or revoked"]
      when 404 then ["api_not_found", "RailsPress API is disabled or the configured mount is wrong"]
      when 422 then ["api_validation_error", "RailsPress API rejected the request contract"]
      when 429 then ["api_rate_limited", "RailsPress API rate limited the request"]
      when 500..599 then ["api_server_error", "RailsPress API returned a server error"]
      else ["api_error", "RailsPress API returned HTTP #{response.status}"]
      end
      api_error!(message, code)
    end

    def api_error!(message, code)
      raise ApiError.new(message, exit_status: 8, code:)
    end
  end
end
