# frozen_string_literal: true

module RailspressAgent
  module TokenInput
    MAX_BYTES = 4_096
    API_PATTERN = /\Arp_[a-z0-9_]+_[a-f0-9]{12}_[a-f0-9]{64}\z/
    BOOTSTRAP_PATTERN = /\Arpb_[a-z0-9_]+_[a-f0-9]{12}_[a-f0-9]{64}\z/

    module_function

    def read(io, type:)
      io.binmode if io.respond_to?(:binmode)
      input = io.read(MAX_BYTES + 1) || "".b
      overflow = input.bytesize > MAX_BYTES || (io.respond_to?(:eof?) && !io.eof?)
      invalid!(type, "token input is too long") if overflow
      invalid!(type, "token input contains a NUL byte") if input.include?("\0")

      value = input.end_with?("\n") ? input.delete_suffix("\n") : input
      invalid!(type, "expected exactly one token line") if value.empty? || value.include?("\n") || value.include?("\r")
      validate(value, type:)
    end

    def validate(value, type:)
      pattern = type == :bootstrap ? BOOTSTRAP_PATTERN : API_PATTERN
      return value if value.is_a?(String) && pattern.match?(value)

      if type == :bootstrap && value.is_a?(String) && API_PATTERN.match?(value)
        invalid!(type, "onboard accepts only a one-time bootstrap key, not an API key")
      end
      invalid!(type, type == :bootstrap ? "invalid bootstrap token" : "refusing to persist an invalid or non-API token")
    end

    def invalid!(type, message)
      error_class = type == :bootstrap ? InvalidBootstrapError : CredentialError
      code = type == :bootstrap ? "invalid_bootstrap_input" : "invalid_credential"
      raise error_class.new(message, exit_status: 2, code:)
    end
    private_class_method :invalid!
  end
end
