# frozen_string_literal: true

require_relative "../test_helper"

class LiveEngineFlowTest < Minitest::Test
  def setup
    skip "live engine flow is opt-in (set RAILSPRESS_LIVE_ENGINE=1)" unless ENV["RAILSPRESS_LIVE_ENGINE"] == "1"

    configured_path = ENV["RAILSPRESS_ENGINE_PATH"]
    skip "set RAILSPRESS_ENGINE_PATH to a local RailsPress engine checkout" if configured_path.nil? || configured_path.empty?

    @engine_path = Pathname(configured_path).expand_path
    skip "RAILSPRESS_ENGINE_PATH is not a RailsPress engine checkout" unless engine_checkout?
  end

  def test_bootstrap_exchange_token_persistence_and_prime
    with_isolated_home do |home|
      Dir.mktmpdir("railspress-live-engine-") do |runtime_directory|
        runtime = Pathname(runtime_directory)
        database = runtime.join("live-engine.sqlite3")
        harness = runtime.join("live_engine_harness.rb")
        token_file = home.join(".railspress", "tokens", "live-engine.test")
        engine_state_before = engine_git_state

        harness.write(harness_source)

        begin
          result = run_command(
            "bundle", "_#{engine_bundler_version}_", "exec", "ruby", harness,
            home:,
            chdir: @engine_path,
            env: {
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
              "RAILSPRESS_LIVE_DUMMY_APP" => @engine_path.join("spec", "dummy"),
              "RAILSPRESS_LIVE_STORE_TOKEN" => ROOT.join("scripts", "store-token"),
              "RAILSPRESS_LIVE_TOKEN_FILE" => token_file
            }
          )

          assert_no_secret_output(result)
          assert result.success?, <<~MESSAGE
            live engine harness failed (exit #{result.status.exitstatus})
            stdout: #{result.stdout}
            stderr: #{result.stderr}
          MESSAGE
          assert_equal "live engine flow passed\n", result.stdout.lines.last
          assert token_file.file?, "store-token did not persist the exchanged API token"
          assert_mode 0o600, token_file
        ensure
          assert_equal engine_state_before, engine_git_state,
            "live flow changed Git-visible files in the engine checkout"
        end
      end
    end
  end

  private

  def engine_checkout?
    @engine_path.directory? &&
      @engine_path.join("Gemfile").file? &&
      @engine_path.join("spec", "dummy", "config", "environment.rb").file? &&
      @engine_path.join("spec", "dummy", "db", "schema.rb").file?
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

  def harness_source
    <<~'RUBY'
      # frozen_string_literal: true

      require "json"
      require "open3"
      require "pathname"
      require "tmpdir"

      def check(condition, message)
        abort("live-engine: #{message}") unless condition
      end

      database = Pathname(ENV.fetch("RAILSPRESS_LIVE_DATABASE")).expand_path
      dummy_app = Pathname(ENV.fetch("RAILSPRESS_LIVE_DUMMY_APP")).expand_path
      store_token = Pathname(ENV.fetch("RAILSPRESS_LIVE_STORE_TOKEN")).expand_path
      token_file = Pathname(ENV.fetch("RAILSPRESS_LIVE_TOKEN_FILE")).expand_path

      check(database.dirname.realpath.to_s.start_with?(Pathname(Dir.tmpdir).realpath.to_s + File::SEPARATOR),
        "database must be temporary")
      check(!database.exist?, "temporary database already exists")
      check(token_file.to_s.start_with?(Pathname(Dir.home).expand_path.join(".railspress", "tokens").to_s + File::SEPARATOR),
        "token destination escaped the temporary HOME")

      require dummy_app.join("config", "environment")
      require "action_dispatch/testing/integration"

      configured_database = ActiveRecord::Base.connection_db_config.database
      check(Pathname(configured_database).expand_path == database, "Rails ignored the temporary DATABASE_URL")

      ActiveRecord::Schema.verbose = false
      load dummy_app.join("db", "schema.rb")

      Railspress.configure do |config|
        config.enable_api
        config.enable_post_images
        config.enable_focal_points
      end

      actor = User.create!(email_address: "live-engine-agent@example.test")
      _bootstrap_key, bootstrap_token = Railspress::AgentBootstrapKey.issue!(
        name: "Agent kit live compatibility",
        actor: actor
      )

      session = ActionDispatch::Integration::Session.new(Rails.application)
      session.host! "www.example.com"
      session.post(
        "/railspress/api/v1/agent_keys/exchange",
        headers: { "Authorization" => "Bearer #{bootstrap_token}" }
      )
      check(session.response.status == 201, "bootstrap exchange did not return 201")

      exchange = JSON.parse(session.response.body)
      api_token = exchange.dig("data", "api_key", "token")
      check(api_token.is_a?(String) && api_token.start_with?("rp_test_"), "exchange omitted a test API token")

      stdout, stderr, status = Open3.capture3(
        store_token.to_s,
        token_file.to_s,
        stdin_data: "#{api_token}\n"
      )
      check(status.success?, "store-token failed")
      check(!stdout.include?(api_token) && !stderr.include?(api_token), "store-token emitted the API token")
      check(token_file.file?, "store-token did not create the token file")

      persisted_token = token_file.binread.chomp
      check(persisted_token == api_token, "persisted API token differs from exchange result")
      api_token = nil
      bootstrap_token = nil

      session.get(
        "/railspress/api/v1/prime",
        headers: { "Authorization" => "Bearer #{persisted_token}" }
      )
      check(session.response.status == 200, "prime did not return 200")

      prime = JSON.parse(session.response.body).fetch("data")
      check(prime.fetch("version") == "v1", "prime version is not v1")
      check(prime.dig("defaults", "post_status") == "draft", "prime default status is not draft")
      check(prime.dig("defaults", "publish_with_explicit_status") == true, "prime lost explicit publish protection")
      check(prime.dig("capabilities", "posts", "create") == true, "prime does not advertise post creation")
      check(prime.dig("capabilities", "posts", "publish_supported") == true, "prime does not advertise explicit publishing")
      check(prime.dig("capabilities", "posts", "content_formats") == %w[html markdown plain auto],
        "prime content formats changed")
      check(prime.dig("endpoints", "posts") == "/railspress/api/v1/posts", "prime posts endpoint changed")

      persisted_token = nil
      puts "live engine flow passed"
    RUBY
  end
end
