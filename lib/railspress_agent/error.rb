# frozen_string_literal: true

module RailspressAgent
  class Error < StandardError
    attr_reader :exit_status, :code, :details

    def initialize(message, exit_status: 1, code: "error", details: {})
      super(message)
      @exit_status = exit_status
      @code = code
      @details = details.freeze
    end
  end

  UsageError = Class.new(Error)
  UnsafePathError = Class.new(Error)
  ConflictError = Class.new(Error)
  InvalidReleaseError = Class.new(Error)
  NetworkError = Class.new(Error)
  CredentialError = Class.new(Error)
  InvalidResponseError = Class.new(Error)
  ApiError = Class.new(Error)
  IncompatibleApiError = Class.new(Error)
  InvalidBootstrapError = Class.new(Error)
  TokenExistsError = Class.new(Error)
  OnboardingIncompleteError = Class.new(Error)
  ExchangeOutcomeUnknownError = Class.new(Error)
end
