# frozen_string_literal: true

module RailspressAgent
  class BootstrapResponse
    attr_reader :api_token

    def initialize(payload:)
      invalid!("bootstrap exchange response must be a JSON object") unless payload.is_a?(Hash)
      data = payload["data"]
      invalid!("bootstrap exchange response must contain a data object") unless data.is_a?(Hash)
      api_key = data["api_key"]
      invalid!("bootstrap exchange response must contain a data.api_key object") unless api_key.is_a?(Hash)
      token = api_key["token"]
      invalid!("bootstrap exchange response is missing data.api_key.token") unless token.is_a?(String)
      @api_token = TokenInput.validate(token, type: :api)
    end

    def inspect
      "#<#{self.class} api_token=[REDACTED]>"
    end

    private

    def invalid!(message)
      raise InvalidResponseError.new(message, exit_status: 2, code: "invalid_response")
    end
  end
end
