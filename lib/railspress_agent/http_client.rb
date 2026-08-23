# frozen_string_literal: true

require "ipaddr"
require "json"
require "net/http"
require "openssl"
require "uri"

module RailspressAgent
  HttpResponse = Data.define(:status, :json, :json_media_type, :redirect, :json_error) do
    def initialize(status:, json:, json_media_type:, redirect:, json_error: nil)
      super
    end

    def valid_json? = json_error.nil?

    def inspect
      "#<#{self.class} status=#{status} json=[REDACTED]>"
    end
  end

  class HttpClient
    MAX_RESPONSE_BYTES = 1_048_576
    REDIRECT_STATUSES = [301, 302, 303, 307, 308].freeze
    NETWORK_ERRORS = [
      SocketError, IOError, EOFError, SystemCallError, Timeout::Error,
      Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout,
      OpenSSL::SSL::SSLError
    ].freeze

    def initialize(open_timeout: 10, read_timeout: 30, write_timeout: 30, max_response_bytes: MAX_RESPONSE_BYTES, transport: nil)
      @open_timeout = open_timeout
      @read_timeout = read_timeout
      @write_timeout = write_timeout
      @max_response_bytes = max_response_bytes
      @transport = transport
    end

    def get_json(uri, bearer_token:)
      request_json(:get, uri, bearer_token:)
    end

    def post_json(uri, bearer_token:)
      request_json(:post, uri, bearer_token:)
    end

    private

    def request_json(method, uri, bearer_token:)
      uri = URI.parse(uri.to_s)
      validate_uri!(uri)
      return normalize_injected(@transport.call(method:, uri:, bearer_token:)) if @transport

      response = perform(method, uri, bearer_token)
      normalize_response(response.fetch(:status), response.fetch(:content_type), response.fetch(:body))
    rescue Error
      raise
    rescue *NETWORK_ERRORS => error
      raise NetworkError.new("authenticated request failed: #{error.class}", exit_status: 12, code: "network_error")
    rescue URI::InvalidURIError
      raise InvalidResponseError.new("invalid authenticated request URI", exit_status: 2, code: "invalid_response")
    end

    def perform(method, uri, bearer_token)
      http = Net::HTTP.new(uri.host, uri.port, nil)
      http.use_ssl = uri.scheme == "https"
      http.verify_mode = OpenSSL::SSL::VERIFY_PEER if http.use_ssl?
      http.open_timeout = @open_timeout
      http.read_timeout = @read_timeout
      http.write_timeout = @write_timeout if http.respond_to?(:write_timeout=)
      http.max_retries = 0 if http.respond_to?(:max_retries=)

      request_class = method == :post ? Net::HTTP::Post : Net::HTTP::Get
      request = request_class.new(uri.request_uri)
      request["Accept"] = "application/json"
      request["Accept-Encoding"] = "identity"
      request["Authorization"] = "Bearer #{bearer_token}"
      request["User-Agent"] = "railspress-agent/#{VERSION}"
      if method == :post
        request.body = ""
        request["Content-Length"] = "0"
      end

      result = nil
      response_status = nil
      http.start do |session|
        session.request(request) do |response|
          response_status = response.code.to_i
          declared = response["content-length"]
          response_too_large!(status: response_status) if declared && Integer(declared, 10) > @max_response_bytes
          body = +"".b
          response.read_body do |chunk|
            response_too_large!(status: response_status) if body.bytesize + chunk.bytesize > @max_response_bytes
            body << chunk
          end
          result = { status: response_status, content_type: response["content-type"], body: }
        end
      end
      result
    rescue ArgumentError
      details = response_status ? { "response_status" => response_status } : {}
      raise InvalidResponseError.new("invalid Content-Length response header", exit_status: 2, code: "invalid_response", details:)
    end

    def normalize_injected(response)
      return response if response.is_a?(HttpResponse)
      normalize_response(response.fetch(:status), response[:content_type], response.fetch(:body, ""))
    end

    def normalize_response(status, content_type, body)
      json_media_type = json_media_type?(content_type)
      json = nil
      json_error = nil
      if json_media_type
        begin
          json = JSON.parse(body)
        rescue JSON::ParserError
          json_error = "API response contains invalid JSON"
        end
      end
      HttpResponse.new(
        status: status.to_i, json:, json_media_type:,
        redirect: REDIRECT_STATUSES.include?(status.to_i), json_error:
      )
    end

    def json_media_type?(content_type)
      media_type = content_type.to_s.split(";", 2).first.to_s.strip.downcase
      media_type == "application/json" || media_type.match?(%r{\Aapplication/[a-z0-9!#$&^_.+-]+\+json\z})
    end

    def validate_uri!(uri)
      valid = uri.is_a?(URI::HTTP) && uri.host && uri.userinfo.nil? && uri.fragment.nil?
      valid &&= uri.scheme == "https" || (uri.scheme == "http" && loopback?(uri.host))
      raise InvalidResponseError.new("authenticated URI must use HTTPS or explicit loopback HTTP", exit_status: 2, code: "invalid_response") unless valid
    end

    def loopback?(host)
      return true if host.casecmp("localhost").zero?
      IPAddr.new(host).loopback?
    rescue IPAddr::InvalidAddressError
      false
    end

    def response_too_large!(status: nil)
      details = status ? { "response_status" => status } : {}
      raise NetworkError.new("API response exceeded the safety limit", exit_status: 12, code: "network_error", details:)
    end
  end
end
