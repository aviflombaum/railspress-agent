# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../../lib/railspress_agent"
require "rbconfig"
require "socket"
require "timeout"

class CliApiFlowTest < Minitest::Test
  COMMAND = ROOT.join("bin/railspress-agent").freeze

  def test_source_cli_process_connects_and_primes_over_loopback
    assert_cli_flow(COMMAND)
  end

  def test_packaged_cli_process_connects_and_primes_over_loopback
    Dir.mktmpdir("railspress-packaged-flow-") do |temporary|
      output = Pathname(temporary).join("release")
      result = RailspressAgent::Archive.build(
        source_root: ROOT, output_directory: output,
        version: RailspressAgent::VERSION, commit: "e" * 40
      )
      package_root = RailspressAgent::Archive.validate_and_extract(
        result.fetch(:archive), destination: Pathname(temporary).join("extract"),
        expected_version: RailspressAgent::VERSION, expected_sha256: result.fetch(:sha256)
      )

      command = Pathname(package_root).join("bin/railspress-agent")
      assert command.executable?
      assert_cli_flow(command)
    end
  end

  private

  def assert_cli_flow(command)
    with_isolated_home do |home|
      server = TCPServer.new("127.0.0.1", 0)
      port = server.addr[1]
      events = Queue.new
      thread = serve_api(server, events)
      project = home.join("project").tap(&:mkpath)
      token_path = home.join(".railspress/tokens/127.0.0.1-#{port}")
      write_manifest(
        project,
        host: "http://127.0.0.1:#{port}",
        api_base: "http://127.0.0.1:#{port}/custom/railspress/api/v1",
        token_file: "$HOME/.railspress/tokens/127.0.0.1-#{port}"
      )

      help = run_command(RbConfig.ruby, command, "help", "onboard", home:)
      assert help.success?, help.stderr
      assert_includes help.stdout, "exchange_outcome_unknown"

      trust = run_command(RbConfig.ruby, command, "config", "trust", "--start", project, home:)
      assert trust.success?, trust.stderr

      connect = run_command(
        RbConfig.ruby, command, "connect", "--json", "--start", project,
        home:, stdin: "#{bootstrap_token}\n"
      )
      assert connect.success?, connect.stderr
      assert_no_secret_output connect
      assert_equal "ok", JSON.parse(connect.stdout).fetch("status")
      assert_equal "unchanged", JSON.parse(connect.stdout).fetch("trust")

      prime = run_command(RbConfig.ruby, command, "prime", "--json", "--start", project, home:)
      assert prime.success?, prime.stderr
      assert_no_secret_output prime
      assert_equal "v1", JSON.parse(prime.stdout).dig("data", "version")

      assert_secret_equal api_token, token_path.read.strip
      assert_mode 0o600, token_path
      observed = 3.times.map { Timeout.timeout(5) { events.pop } }
      assert_equal ["POST", "GET", "GET"], observed.map { |event| event.fetch(:method) }
      assert_equal [
        "/custom/railspress/api/v1/agent_keys/exchange",
        "/custom/railspress/api/v1/prime",
        "/custom/railspress/api/v1/prime"
      ], observed.map { |event| event.fetch(:path) }
      assert_equal Digest::SHA256.hexdigest("Bearer #{bootstrap_token}"), observed.first.fetch(:authorization_digest)
      assert_equal Digest::SHA256.hexdigest("Bearer #{api_token}"), observed.last.fetch(:authorization_digest)
    ensure
      server&.close unless server&.closed?
      thread&.join(5)
    end
  end

  def serve_api(server, events)
    runtime_api_token = api_token
    Thread.new do
      3.times do
        socket = server.accept
        request_line = socket.gets
        headers = {}
        while (line = socket.gets)
          break if line == "\r\n"
          name, value = line.split(":", 2)
          headers[name.downcase] = value.to_s.strip
        end
        method, path, = request_line.split
        events << {
          method:,
          path:,
          authorization_digest: Digest::SHA256.hexdigest(headers.fetch("authorization"))
        }
        body = if method == "POST"
          ROOT.join("test/fixtures/api/bootstrap_exchange_201.json").read.sub("__RUNTIME_API_TOKEN__", runtime_api_token)
        else
          JSON.generate(parse_json_fixture("prime_minimal_v1.json"))
        end
        status = method == "POST" ? "201 Created" : "200 OK"
        socket.write("HTTP/1.1 #{status}\r\nContent-Type: application/json\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
        socket.close
      end
    ensure
      server.close unless server.closed?
    end
  end
end
