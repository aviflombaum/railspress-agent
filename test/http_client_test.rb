# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/railspress_agent"
require "socket"

class HttpClientTest < Minitest::Test
  def test_loopback_request_disables_proxy_env_and_sends_expected_headers
    request = nil
    with_server("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\nConnection: close\r\n\r\n{\"ok\":true}") do |uri, captured|
      previous = ENV["http_proxy"]
      ENV["http_proxy"] = "http://127.0.0.1:1"
      response = RailspressAgent::HttpClient.new.get_json(uri, bearer_token: api_token)
      request = captured.call
      assert_equal 200, response.status
      assert_equal true, response.json.fetch("ok")
    ensure
      ENV["http_proxy"] = previous
    end

    headers = request.lines.to_h do |line|
      name, value = line.split(":", 2)
      [name.to_s.downcase, value.to_s.strip]
    end
    assert_equal Digest::SHA256.hexdigest("Bearer #{api_token}"), Digest::SHA256.hexdigest(headers.fetch("authorization"))
    assert_equal "application/json", headers.fetch("accept")
    assert_equal "identity", headers.fetch("accept-encoding")
  end

  def test_every_redirect_is_returned_without_a_second_request
    RailspressAgent::HttpClient::REDIRECT_STATUSES.each do |status|
      with_server("HTTP/1.1 #{status} Redirect\r\nLocation: http://127.0.0.1:1/elsewhere\r\nContent-Length: 0\r\nConnection: close\r\n\r\n") do |uri, _captured|
        response = RailspressAgent::HttpClient.new.get_json(uri, bearer_token: api_token)
        assert response.redirect
        assert_equal status, response.status
      end
    end
  end

  def test_rejects_declared_oversized_response
    with_server("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 100\r\nConnection: close\r\n\r\n{}") do |uri, _captured|
      error = assert_raises(RailspressAgent::NetworkError) do
        RailspressAgent::HttpClient.new(max_response_bytes: 10).get_json(uri, bearer_token: api_token)
      end
      assert_equal 12, error.exit_status
    end
  end

  def test_rejects_streamed_oversized_response_without_content_length
    body = "{" + (" " * 20)
    with_server("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\n\r\n#{body}") do |uri, _captured|
      error = assert_raises(RailspressAgent::NetworkError) do
        RailspressAgent::HttpClient.new(max_response_bytes: 10).get_json(uri, bearer_token: api_token)
      end
      assert_equal 200, error.details.fetch("response_status")
    end
  end

  def test_invalid_content_length_preserves_response_status
    with_server("HTTP/1.1 201 Created\r\nContent-Type: application/json\r\nContent-Length: nope\r\nConnection: close\r\n\r\n{}") do |uri, _captured|
      error = assert_raises(RailspressAgent::InvalidResponseError) do
        RailspressAgent::HttpClient.new.get_json(uri, bearer_token: api_token)
      end
      assert_equal 201, error.details.fetch("response_status")
    end
  end

  def test_malformed_json_preserves_status_for_caller_classification
    response = RailspressAgent::HttpClient.new(transport: ->(**) {
      { status: 503, content_type: "application/json", body: "{" }
    }).get_json("https://blog.example.test/api", bearer_token: api_token)

    assert_equal 503, response.status
    refute response.valid_json?
    assert_nil response.json
  end

  def test_rejects_non_loopback_http_before_transport
    error = assert_raises(RailspressAgent::InvalidResponseError) do
      RailspressAgent::HttpClient.new(transport: ->(**) { flunk }).get_json("http://example.test/api", bearer_token: api_token)
    end
    assert_equal "invalid_response", error.code
  end

  def test_response_inspection_never_contains_exchange_token
    response = RailspressAgent::HttpResponse.new(
      status: 201,
      json: { "data" => { "api_key" => { "token" => api_token } } },
      json_media_type: true,
      redirect: false
    )
    refute_match TOKEN_PATTERN, response.inspect
    assert_includes response.inspect, "[REDACTED]"
  end

  def test_accepts_structured_json_media_type_and_classifies_network_errors
    response = RailspressAgent::HttpClient.new(transport: ->(**) {
      { status: 200, content_type: "application/vnd.railspress+json", body: "{\"ok\":true}" }
    }).get_json("https://blog.example.test/api", bearer_token: api_token)
    assert_equal true, response.json.fetch("ok")

    error = assert_raises(RailspressAgent::NetworkError) do
      RailspressAgent::HttpClient.new(transport: ->(**) { raise OpenSSL::SSL::SSLError }).get_json(
        "https://blog.example.test/api", bearer_token: api_token
      )
    end
    assert_equal 12, error.exit_status
  end

  private

  def with_server(response)
    server = TCPServer.new("127.0.0.1", 0)
    captured = Queue.new
    thread = Thread.new do
      socket = server.accept
      request = +""
      request << socket.gets until request.end_with?("\r\n\r\n")
      captured << request
      socket.write(response)
      socket.close
    ensure
      server.close
    end
    yield URI("http://127.0.0.1:#{server.addr[1]}/api"), -> { captured.pop }
  ensure
    thread&.join(5)
    server&.close unless server&.closed?
  end
end
