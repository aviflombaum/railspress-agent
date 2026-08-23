# frozen_string_literal: true

require "json"
require "optparse"
require "tmpdir"

module RailspressAgent
  class CLI
    USAGE = <<~TEXT
      Usage: railspress-agent COMMAND [OPTIONS]
             railspress-agent --version

      Commands:
        version
        help [COMMAND]
        install codex|claude|all [--source PATH] [--interactive|--non-interactive]
          [--fix-permissions]
          [--add-to-path] [--profile FILE] [--dry-run]
        migrate-source-install codex|claude|all [--dry-run]
        doctor [--start DIR] [--json]
        update [--version VERSION] [--dry-run]
        rollback [VERSION] [--dry-run]
        uninstall [codex|claude|all] [--dry-run]
        config check [--start DIR]
        config trust [--start DIR] [--replace]
        prime [--start DIR] [--json]
        onboard [--start DIR] [--json]
        token store TOKEN_FILE
    TEXT

    def initialize(arguments, environment: ENV, input: $stdin, output: $stdout, error: $stderr, terminal: :auto, http_client: nil)
      @arguments = arguments.dup
      @environment = environment
      @input = input
      @output = output
      @error = error
      @paths = Paths.new(environment:)
      @lifecycle = Lifecycle.new(paths: @paths, environment:, output:)
      @install_setup = InstallSetup.new(paths: @paths, environment:, output:, terminal:)
      @http_client = http_client || HttpClient.new
    end

    def run
      command = @arguments.shift
      status = case command
      when "version", "--version" then version
      when "help", "--help", "-h", nil then help
      when "install" then install
      when "migrate-source-install" then migrate_source
      when "doctor" then doctor
      when "update" then update
      when "rollback" then rollback
      when "uninstall" then uninstall
      when "config" then config
      when "prime" then prime
      when "onboard" then onboard
      when "token" then token
      when "internal-install-archive" then internal_install_archive
      else
        raise UsageError.new("unknown command: #{command}\n#{USAGE}", exit_status: 64, code: "usage")
      end
      status || 0
    rescue Error => exception
      @error.puts "railspress-agent: #{exception.message}"
      exception.exit_status
    rescue OptionParser::ParseError => exception
      @error.puts "railspress-agent: #{exception.message}"
      64
    end

    private

    def version
      ensure_no_arguments!
      @output.puts VERSION
    end

    def help
      @output.puts USAGE
    end

    def install
      selection = @arguments.shift
      raise UsageError.new("install requires codex, claude, or all", exit_status: 64, code: "usage") unless selection
      options = { dry_run: false, source: nil }.merge(install_setup_defaults)
      parser = OptionParser.new do |opts|
        opts.on("--source PATH") { |value| options[:source] = value }
        opts.on("--dry-run") { options[:dry_run] = true }
        add_install_setup_options(opts, options)
      end
      parser.parse!(@arguments)
      ensure_no_arguments!
      action = @install_setup.prepare(**install_setup_arguments(options), dry_run: options[:dry_run])
      if options[:source]
        @lifecycle.install_source(selection, checkout: options[:source], dry_run: options[:dry_run])
      else
        @lifecycle.install_adapters(selection, dry_run: options[:dry_run])
      end
      @install_setup.finish(action, dry_run: options[:dry_run])
    end

    def migrate_source
      selection = @arguments.shift
      dry_run = extract_dry_run!(@arguments)
      ensure_no_arguments!
      raise UsageError.new("migration requires codex, claude, or all", exit_status: 64, code: "usage") unless selection
      @lifecycle.migrate_source(selection, dry_run:)
    end

    def doctor
      options = { json: false, start: nil }
      parser = OptionParser.new do |opts|
        opts.on("--start DIR") { |value| options[:start] = value }
        opts.on("--json") { options[:json] = true }
      end
      parser.parse!(@arguments)
      ensure_no_arguments!
      payload = @lifecycle.doctor(start: options[:start])
      if options[:json]
        @output.puts JSON.generate(payload)
      else
        @output.puts "RailsPress Agent #{payload.fetch("version")}"
        @output.puts "Install mode: #{payload.fetch("mode")}"
        @output.puts "Active release: #{payload["active"] || "none"}"
        @output.puts "Command shim: #{payload.fetch("shim")}"
        payload.fetch("issues").each { |issue| @output.puts "Issue: #{issue}" }
      end
      raise Error.new("doctor found #{payload.fetch("issues").length} issue(s)", exit_status: 7, code: "doctor_broken") unless payload["status"] == "ok"
    end

    def update
      options = { version: nil, dry_run: false }
      parser = OptionParser.new do |opts|
        opts.on("--version VERSION") { |value| options[:version] = value }
        opts.on("--dry-run") { options[:dry_run] = true }
      end
      parser.parse!(@arguments)
      ensure_no_arguments!
      client = ReleaseClient.new
      state = Metadata.read(@paths.install_metadata, expected_mode: "release")
      version = options[:version] || client.resolve_latest
      if !options[:version] && state && RailspressAgent.version_major(version) != RailspressAgent.version_major(state.fetch("active"))
        raise ConflictError.new("automatic update will not cross a major version; use --version #{version} explicitly", exit_status: 5, code: "major_update_requires_pin")
      end
      selection = state ? state.fetch("adapters", {}).keys : []
      Dir.mktmpdir("railspress-agent-download-") do |directory|
        download = client.download(version, directory)
        @lifecycle.install_archive(
          archive: download.fetch(:archive), version:, sha256: download.fetch(:sha256),
          selection:, dry_run: options[:dry_run]
        )
      end
    end

    def rollback
      dry_run = extract_dry_run!(@arguments)
      version = @arguments.shift
      ensure_no_arguments!
      @lifecycle.rollback(version, dry_run:)
    end

    def uninstall
      dry_run = extract_dry_run!(@arguments)
      selection = @arguments.shift
      ensure_no_arguments!
      @lifecycle.uninstall(selection, dry_run:)
    end

    def config
      action = @arguments.shift
      unless %w[check trust].include?(action)
        raise UsageError.new("config requires check or trust", exit_status: 64, code: "usage")
      end
      parsed = ProjectConfig.parse_start(
        @arguments,
        usage: "usage: railspress-agent config #{action} [--start DIR]#{action == "trust" ? " [--replace]" : ""}",
        allow_replace: action == "trust"
      )
      result = if parsed.is_a?(ProjectConfig::Result)
        parsed
      else
        start, replace = parsed
        validation = ProjectConfig.validate(start, environment: @environment)
        action == "trust" ? ProjectConfig.trust(validation, replace:) : ProjectConfig.check_trust(validation)
      end
      @output.puts JSON.generate(result.payload)
      raise Error.new("project configuration command failed", exit_status: result.exit_status, code: "project_config") unless result.exit_status.zero?
    end

    def prime
      options = api_options!("prime")
      present_api_command(json: options[:json]) do
        context = trusted_context(options[:start])
        response = PrimeClient.new(
          context:,
          credential_reader: CredentialReader.new(context:),
          http: @http_client
        ).call
        if options[:json]
          @output.puts JSON.generate(prime_payload(context, response))
        else
          print_prime(context, response)
        end
      end
    end

    def onboard
      options = api_options!("onboard")
      present_api_command(json: options[:json], milestones: true) do
        context = trusted_context(options[:start])
        store = TokenStore.new(destination: context.canonical_token_path, home: context.home)
        reader = CredentialReader.new(context:)
        prime_client = PrimeClient.new(context:, http: @http_client)
        result = Onboarding.new(
          context:, input: @input, token_store: store, credential_reader: reader,
          http: @http_client, prime_client:
        ).call
        if options[:json]
          payload = {
            "status" => "ok", "manifest_path" => context.manifest_path,
            "host" => context.canonical_host, "api_base" => context.canonical_api_base,
            "stored" => true, "prime" => { "version" => result.prime_response.version }
          }
          key_status = result.prime_response.key&.fetch("status", nil)
          payload["prime"]["key_status"] = key_status if key_status
          @output.puts JSON.generate(payload)
        else
          @output.puts "RailsPress onboarding completed."
          @output.puts "Project: #{context.manifest_path}"
          @output.puts "Host: #{context.canonical_host}"
          @output.puts "API token stored securely."
          suffix = result.prime_response.key&.fetch("status", nil)
          @output.puts "Prime: RailsPress API #{result.prime_response.version}#{suffix ? " (key #{suffix})" : ""}"
        end
      end
    end

    def token
      action = @arguments.shift
      unless action == "store" && @arguments.length == 1
        raise UsageError.new("usage: railspress-agent token store TOKEN_FILE", exit_status: 64, code: "usage")
      end
      script = File.expand_path("../../scripts/store-token", __dir__)
      clean_environment = {
        "HOME" => @environment.fetch("HOME"),
        "PATH" => @environment.fetch("PATH", "/usr/bin:/bin"),
        "LC_ALL" => "C",
        "LANG" => "C"
      }
      exec(clean_environment, script, @arguments.fetch(0), in: @input, out: @output, err: @error, unsetenv_others: true)
    end

    def api_options!(command)
      options = { json: false, start: Dir.pwd }
      parser = OptionParser.new do |opts|
        opts.on("--start DIR") { |value| options[:start] = value }
        opts.on("--json") { options[:json] = true }
      end
      parser.parse!(@arguments)
      ensure_no_arguments!
      options
    rescue OptionParser::ParseError => error
      raise UsageError.new("#{error.message}; usage: railspress-agent #{command} [--start DIR] [--json]", exit_status: 64, code: "usage")
    end

    def trusted_context(start)
      validation = ProjectConfig.validate(start, environment: @environment)
      result = ProjectConfig.check_trust(validation)
      return result.context if result.exit_status.zero?

      status = result.payload.fetch(:status, result.payload["status"] || "project_config")
      raise Error.new(
        "project configuration is #{status}",
        exit_status: result.exit_status,
        code: status.to_s,
        details: { "project" => result.payload }
      )
    end

    def present_api_command(json:, milestones: false)
      yield
      0
    rescue Error => exception
      if json
        payload = { "status" => "error", "code" => exception.code, "message" => exception.message }
        payload.merge!(exception.details)
        if milestones
          defaults = Onboarding::MILESTONES.to_h { |name| [name, false] }
          payload["milestones"] = defaults.merge(payload.fetch("milestones", {}))
        end
        @output.puts JSON.generate(payload)
      else
        @error.puts "railspress-agent: #{exception.message}"
      end
      exception.exit_status
    end

    def prime_payload(context, response)
      {
        "status" => "ok", "manifest_path" => context.manifest_path,
        "host" => context.canonical_host, "api_base" => context.canonical_api_base,
        **response.to_h
      }
    end

    def print_prime(context, response)
      @output.puts "RailsPress API #{response.version}"
      @output.puts "Host: #{context.canonical_host}"
      if response.key
        label = [response.key["status"], response.key["name"] && "(#{response.key["name"]})"].compact.join(" ")
        @output.puts "Key: #{label}"
      end
      @output.puts "Default post status: #{response.default_post_status}"
      @output.puts "Publishing requires explicit status: #{response.publishing_explicit? ? "yes" : "no"}"
      posts = response.normalized_capabilities.fetch("posts").select { |_name, enabled| enabled == true }.keys
      @output.puts "Posts: #{posts.join(", ")}" unless posts.empty?
    end

    def internal_install_archive
      options = { version: nil, sha256: nil, selection: "all", dry_run: false }.merge(install_setup_defaults)
      archive = @arguments.shift
      parser = OptionParser.new do |opts|
        opts.on("--version VERSION") { |value| options[:version] = value }
        opts.on("--sha256 SHA256") { |value| options[:sha256] = value }
        opts.on("--adapters VALUE") { |value| options[:selection] = value == "none" ? [] : value }
        opts.on("--dry-run") { options[:dry_run] = true }
        add_install_setup_options(opts, options)
      end
      parser.parse!(@arguments)
      ensure_no_arguments!
      unless archive && options[:version] && options[:sha256]
        raise UsageError.new("internal archive install requires archive, version, and sha256", exit_status: 64, code: "usage")
      end
      action = @install_setup.prepare(**install_setup_arguments(options), dry_run: options[:dry_run])
      @lifecycle.install_archive(archive:, version: options[:version], sha256: options[:sha256], selection: options[:selection], dry_run: options[:dry_run])
      @install_setup.finish(action, dry_run: options[:dry_run])
    end

    def install_setup_defaults
      { interactive: nil, fix_permissions: false, add_to_path: false, profile: nil }
    end

    def add_install_setup_options(parser, options)
      parser.on("--interactive") { set_interaction_mode(options, true) }
      parser.on("--non-interactive") { set_interaction_mode(options, false) }
      parser.on("--fix-permissions") { options[:fix_permissions] = true }
      parser.on("--add-to-path") { options[:add_to_path] = true }
      parser.on("--profile FILE") { |value| options[:profile] = value }
    end

    def install_setup_arguments(options)
      options.slice(:interactive, :fix_permissions, :add_to_path, :profile)
    end

    def set_interaction_mode(options, value)
      if !options[:interactive].nil? && options[:interactive] != value
        raise UsageError.new("choose only one interaction mode", exit_status: 64, code: "usage")
      end
      options[:interactive] = value
    end

    def extract_dry_run!(arguments)
      present = arguments.delete("--dry-run")
      !!present
    end

    def ensure_no_arguments!
      return if @arguments.empty?
      raise UsageError.new("unexpected arguments: #{@arguments.join(" ")}", exit_status: 64, code: "usage")
    end
  end
end
