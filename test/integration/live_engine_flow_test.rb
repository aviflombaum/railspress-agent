# frozen_string_literal: true

require_relative "../test_helper"
require "net/http"
require "rbconfig"
require "socket"
require "timeout"

class LiveEngineFlowTest < Minitest::Test
  COMMAND = ROOT.join("bin/railspress-agent").freeze
  ServerStartupError = Class.new(StandardError)

  def setup
    skip "live engine flow is opt-in (set RAILSPRESS_LIVE_ENGINE=1)" unless ENV["RAILSPRESS_LIVE_ENGINE"] == "1"
    configured_path = ENV["RAILSPRESS_ENGINE_PATH"]
    skip "set RAILSPRESS_ENGINE_PATH to a local RailsPress engine checkout" if configured_path.nil? || configured_path.empty?
    @engine_path = Pathname(configured_path).expand_path
    skip "RAILSPRESS_ENGINE_PATH is not a RailsPress engine checkout" unless engine_checkout?
    @agent_command = configured_agent_command
  end

  def test_real_cli_connect_persistence_and_prime
    with_isolated_home do |home|
      Dir.mktmpdir("railspress-live-engine-") do |runtime_directory|
        runtime = Pathname(runtime_directory)
        database = runtime.join("live-engine.sqlite3")
        bootstrap_file = home.join("bootstrap-input")
        setup_script = runtime.join("prepare_engine.rb")
        server_log = runtime.join("server.log")
        engine_state_before = engine_git_state
        setup_script.write(setup_source)

        environment = engine_environment(home:, database:, bootstrap_file:)
        prepared = run_command(
          *engine_bundle_command, "exec", "ruby", setup_script,
          home:, chdir: @engine_path, env: environment
        )
        assert_no_secret_output(prepared)
        assert prepared.success?, "engine preparation failed: #{prepared.stderr}"
        assert_mode 0o600, bootstrap_file

        server_pid, port = start_engine_server(environment, server_log)
        project = home.join("project").tap(&:mkpath)
        token_file = home.join(".railspress/tokens/live-engine-#{port}")
        write_manifest(
          project,
          host: "http://127.0.0.1:#{port}",
          api_base: "http://127.0.0.1:#{port}/railspress/api/v1",
          token_file: "$HOME/.railspress/tokens/live-engine-#{port}"
        )

        trust = run_command(*@agent_command, "config", "trust", "--start", project, home:)
        assert trust.success?, trust.stderr

        bootstrap_token = bootstrap_file.binread.chomp
        connect = run_command(
          *@agent_command, "connect", "--json", "--start", project,
          home:, stdin: "#{bootstrap_token}\n"
        )
        bootstrap_token = nil
        assert_no_secret_output(connect)
        assert connect.success?, "live connect failed: #{connect.stderr}"
        assert_equal "ok", JSON.parse(connect.stdout).fetch("status")
        assert_equal "unchanged", JSON.parse(connect.stdout).fetch("trust")

        prime = run_command(*@agent_command, "prime", "--json", "--start", project, home:)
        assert_no_secret_output(prime)
        assert prime.success?, "live prime failed: #{prime.stderr}"
        payload = JSON.parse(prime.stdout)
        assert_equal "v1", payload.dig("data", "version")
        assert_equal true, payload.dig("data", "capabilities", "posts", "create")
        assert_equal "draft", payload.dig("data", "defaults", "post_status")
        assert token_file.file?
        assert_mode 0o600, token_file
      ensure
        stop_server(server_pid)
        bootstrap_file&.unlink if bootstrap_file&.exist?
        assert_equal engine_state_before, engine_git_state,
          "live flow changed Git-visible files in the engine checkout" if engine_state_before
      end
    end
  end

  private

  def configured_agent_command
    configured_path = ENV["RAILSPRESS_LIVE_COMMAND"]
    return [RbConfig.ruby, COMMAND] if configured_path.nil? || configured_path.empty?

    path = Pathname(configured_path).expand_path
    assert path.file?, "RAILSPRESS_LIVE_COMMAND must name an installed CLI executable"
    assert path.executable?, "RAILSPRESS_LIVE_COMMAND is not executable"
    [path.to_s]
  end

  def engine_checkout?
    @engine_path.directory? &&
      @engine_path.join("Gemfile").file? &&
      @engine_path.join("spec/dummy/config/environment.rb").file? &&
      @engine_path.join("spec/dummy/db/schema.rb").file?
  end

  def engine_git_state
    stdout, status = Open3.capture2("git", "status", "--porcelain=v1", "--untracked-files=all", chdir: @engine_path.to_s)
    assert status.success?, "could not inspect engine checkout state"
    stdout
  end

  def engine_bundler_version
    lockfile = @engine_path.join("Gemfile.lock").read
    version = lockfile[/^BUNDLED WITH\n\s+([^\s]+)\s*$/, 1]
    assert version, "engine Gemfile.lock does not record its Bundler version"
    version
  end

  def engine_bundle_command
    [RbConfig.ruby, Gem.bin_path("bundler", "bundle", engine_bundler_version)]
  rescue Gem::GemNotFoundException
    flunk("RailsPress Engine requires Bundler #{engine_bundler_version}; install its dependencies before running the live flow")
  end

  def engine_environment(home:, database:, bootstrap_file:)
    {
      "BUNDLE_BIN_PATH" => nil,
      "BUNDLE_GEMFILE" => @engine_path.join("Gemfile"),
      "BUNDLE_LOCKFILE" => nil,
      "BUNDLER_SETUP" => nil,
      "BUNDLER_VERSION" => nil,
      "RUBYLIB" => nil,
      "RUBYOPT" => nil,
      "RAILS_ENV" => "test",
      "RAILS_LOG_TO_STDOUT" => "1",
      "DATABASE_URL" => "sqlite3:#{database}",
      "RAILSPRESS_LIVE_DATABASE" => database,
      "RAILSPRESS_LIVE_DUMMY_APP" => @engine_path.join("spec/dummy"),
      "RAILSPRESS_LIVE_BOOTSTRAP_FILE" => bootstrap_file,
      "HOME" => home
    }
  end

  def spawn_engine_server(environment, port, log_path)
    command = [
      *engine_bundle_command, "exec", "rails", "server",
      "--environment", "test", "--binding", "127.0.0.1", "--port", port.to_s
    ]
    log = File.open(log_path, "wb", 0o600)
    Process.spawn(
      sanitized_environment(home: environment.fetch("HOME"), extra: environment),
      *command,
      chdir: @engine_path.join("spec/dummy").to_s,
      out: log,
      err: log,
      pgroup: true
    )
  ensure
    log&.close
  end

  def start_engine_server(environment, log_path)
    errors = []
    3.times do
      port = available_port
      pid = spawn_engine_server(environment, port, log_path)
      wait_for_api(port, pid, log_path)
      return [pid, port]
    rescue ServerStartupError => error
      errors << error.message
      stop_server(pid)
      raise unless error.message.match?(/address already in use/i)
    end

    flunk("engine server could not reserve a loopback port: #{errors.join("; ")}")
  end

  def wait_for_api(port, pid, log_path)
    Timeout.timeout(20) do
      loop do
        waited = Process.waitpid(pid, Process::WNOHANG)
        raise ServerStartupError, "engine server exited before readiness: #{redacted(log_path.read)}" if waited
        begin
          http = Net::HTTP.new("127.0.0.1", port, nil)
          http.open_timeout = 1
          http.read_timeout = 1
          http.max_retries = 0 if http.respond_to?(:max_retries=)
          response = http.get("/railspress/api/v1/prime", { "Accept" => "application/json" })
          return if response.code.to_i == 401
        rescue SystemCallError, IOError, Timeout::Error
          nil
        end
        sleep 0.05
      end
    end
  rescue Timeout::Error
    raise ServerStartupError, "engine server did not become ready: #{redacted(log_path.read)}"
  end

  def stop_server(pid)
    return unless pid
    Process.kill("TERM", -pid)
    Timeout.timeout(10) { Process.wait(pid) }
  rescue Errno::ESRCH, Errno::ECHILD
    nil
  rescue Timeout::Error
    Process.kill("KILL", -pid)
    Process.wait(pid)
  end

  def available_port
    server = TCPServer.new("127.0.0.1", 0)
    server.addr[1]
  ensure
    server&.close
  end

  def setup_source
    <<~'RUBY'
      # frozen_string_literal: true

      require "pathname"

      database = Pathname(ENV.fetch("RAILSPRESS_LIVE_DATABASE")).expand_path
      dummy_app = Pathname(ENV.fetch("RAILSPRESS_LIVE_DUMMY_APP")).expand_path
      bootstrap_file = Pathname(ENV.fetch("RAILSPRESS_LIVE_BOOTSTRAP_FILE")).expand_path
      abort "database already exists" if database.exist?

      require dummy_app.join("config/environment")
      ActiveRecord::Schema.verbose = false
      load dummy_app.join("db/schema.rb")

      actor = User.create!(email_address: "live-engine-agent@example.test")
      _key, bootstrap_token = Railspress::AgentBootstrapKey.issue!(
        name: "Agent CLI live compatibility",
        actor: actor
      )
      File.open(bootstrap_file, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
        file.write(bootstrap_token)
        file.write("\n")
        file.flush
        file.fsync
      end
      bootstrap_token = nil
      puts "live engine prepared"
    RUBY
  end
end
