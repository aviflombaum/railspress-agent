# frozen_string_literal: true

module RailspressAgent
  class Error < StandardError
    attr_reader :exit_status, :code

    def initialize(message, exit_status: 1, code: "error")
      super(message)
      @exit_status = exit_status
      @code = code
    end
  end

  UsageError = Class.new(Error)
  UnsafePathError = Class.new(Error)
  ConflictError = Class.new(Error)
  InvalidReleaseError = Class.new(Error)
  NetworkError = Class.new(Error)
end
