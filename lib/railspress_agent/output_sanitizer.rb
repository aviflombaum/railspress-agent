# frozen_string_literal: true

module RailspressAgent
  module OutputSanitizer
    TOKEN_PATTERN = /\brp(?:b)?_[a-z0-9_]+_[a-f0-9]{12}_[a-f0-9]{64}\b/i
    BEARER_PATTERN = /(Authorization\s*:\s*Bearer\s+)[^\s]+/i
    CONTROL_PATTERN = /[[:cntrl:]]/

    module_function

    def serialize(value)
      case value
      when Hash
        value.to_h { |key, item| [display(key), serialize(item)] }
      when Array
        value.map { |item| serialize(item) }
      when String
        redact(value)
      else
        value
      end
    end

    def display(value)
      redact(value.to_s).gsub(CONTROL_PATTERN, "?")
    end

    def redact(value)
      value.to_s.gsub(TOKEN_PATTERN, "[REDACTED]").gsub(BEARER_PATTERN, '\\1[REDACTED]')
    end
  end
end
