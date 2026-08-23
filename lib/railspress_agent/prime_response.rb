# frozen_string_literal: true

require "uri"

module RailspressAgent
  class PrimeResponse
    attr_reader :data, :resolved_endpoints

    def initialize(payload:, host:)
      incompatible!("prime response must be a JSON object") unless payload.is_a?(Hash)
      @data = payload["data"]
      incompatible!("prime response must contain a data object") unless @data.is_a?(Hash)
      incompatible!("RailsPress API major is incompatible") unless @data["version"] == "v1"
      validate_baseline!
      @resolved_endpoints = resolve_endpoints(@data.fetch("endpoints"), host)
    end

    def version = @data.fetch("version")
    def default_post_status = @data.dig("defaults", "post_status")
    def publishing_explicit? = @data.dig("defaults", "publish_with_explicit_status") != false
    def posts_create? = @data.dig("capabilities", "posts", "create")
    def key = @data["key"].is_a?(Hash) ? @data["key"] : nil

    def normalized_capabilities
      capabilities = @data.fetch("capabilities")
      {
        "posts" => capabilities.fetch("posts"),
        "post_imports" => capabilities.fetch("post_imports", { "create" => false, "read" => false, "formats" => [] }),
        "post_media" => capabilities.fetch("post_media", { "inline_images" => false, "header_image" => false, "gallery_images" => false }),
        "taxonomies" => capabilities.fetch("taxonomies", { "categories" => false, "tags" => false })
      }
    end

    def to_h
      { "data" => @data, "resolved_endpoints" => @resolved_endpoints }
    end

    private

    def validate_baseline!
      defaults = @data["defaults"]
      capabilities = @data["capabilities"]
      posts = capabilities["posts"] if capabilities.is_a?(Hash)
      endpoints = @data["endpoints"]
      status = defaults["post_status"] if defaults.is_a?(Hash)
      create = posts["create"] if posts.is_a?(Hash)

      incompatible!("prime defaults.post_status must be a non-empty string") unless status.is_a?(String) && !status.empty?
      incompatible!("prime capabilities.posts.create must be boolean") unless create == true || create == false
      incompatible!("prime endpoints must be an object") unless endpoints.is_a?(Hash)
      %w[prime posts].each do |name|
        value = endpoints[name]
        incompatible!("prime endpoint #{name} must be a non-empty string") unless value.is_a?(String) && !value.empty?
      end
    end

    def resolve_endpoints(endpoints, host)
      endpoints.each_with_object({}) do |(name, value), resolved|
        incompatible!("prime endpoint #{name} must be a non-empty string") unless value.is_a?(String) && !value.empty?
        resolved[name] = resolve_endpoint(value, host)
      end
    end

    def resolve_endpoint(value, host)
      incompatible!("endpoint is protocol-relative") if value.start_with?("//")
      endpoint = URI.parse(value)
      incompatible!("endpoint contains userinfo, query, or fragment") if endpoint.userinfo || endpoint.query || endpoint.fragment
      incompatible!("endpoint uses an unsupported scheme") if endpoint.scheme && !%w[http https].include?(endpoint.scheme)
      resolved = URI.join(host.end_with?("/") ? host : "#{host}/", value)
      expected = URI.parse(host)
      incompatible!("endpoint changes origin") unless origin(resolved) == origin(expected)
      resolved.to_s
    rescue URI::InvalidURIError
      incompatible!("endpoint is malformed")
    end

    def origin(uri)
      [uri.scheme&.downcase, uri.host&.downcase, uri.port]
    end

    def incompatible!(message)
      raise IncompatibleApiError.new(message, exit_status: 9, code: "incompatible_api")
    end
  end
end
