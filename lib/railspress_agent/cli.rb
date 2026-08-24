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
        connect [--start DIR] [--json]
        prime [--start DIR] [--json]
        onboard [--start DIR] [--json]
        token store TOKEN_FILE
    TEXT

    COMMAND_HELP = {
      "prime" => <<~TEXT,
        Usage: railspress-agent prime [--start DIR] [--json]

        Validate project trust, securely read the managed API credential, and
        call the authenticated RailsPress /prime endpoint without redirects or retries.

        --start DIR  Start nearest-manifest discovery from DIR (default: current directory).
        --json       Emit exactly one token-free JSON object for success or failure.
      TEXT
      "onboard" => <<~TEXT,
        Usage: railspress-agent onboard [--start DIR] [--json]

        Exchange one bootstrap token read from stdin, store the returned API key
        without replacing an existing credential, and verify it through /prime.
        Never retry automatically after exchange_outcome_unknown; inspect or revoke
        the server-side key and create a new bootstrap key.

        --start DIR  Start nearest-manifest discovery from DIR (default: current directory).
        --json       Emit one token-free JSON object with onboarding milestones.
      TEXT
      "connect" => <<~TEXT,
        Usage: railspress-agent connect [--start DIR] [--json]

        Connect a project for first-time use. Validate its RAILSPRESS.md and ask
        for explicit local trust approval when needed. Read one Agent Setup Key
        from stdin, store only the exchanged API key, and verify /prime.

        Trust mismatches and existing credentials are never replaced.

        --start DIR  Start nearest-manifest discovery from DIR (default: current directory).
        --json       Emit one token-free JSON object with onboarding milestones.
      TEXT
    }.freeze

    def initialize(arguments, environment: ENV, input: $stdin, output: $stdout, error: $stderr, terminal: :auto, http_client: nil)
      @arguments = arguments.dup
      @environment = environment
      @input = input
      @output = output
      @error = error
      @paths = Paths.new(environment:)
      @lifecycle = Lifecycle.new(paths: @paths, environment:, output:)
      @install_setup = InstallSetup.new(paths: @paths, environment:, output:, terminal:)
      @terminal = terminal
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
      when "connect" then connect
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
      command = @arguments.shift
      ensure_no_arguments!
      return @output.puts USAGE unless command

      help = COMMAND_HELP[command]
      raise UsageError.new("unknown help command: #{command}", exit_status: 64, code: "usage") unless help
      @output.puts help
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
      print_install_summary unless options[:dry_run]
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
        if payload.fetch("adapters").empty?
          @output.puts "Coding-agent skills: none installed"
        else
          payload.fetch("adapters").each do |runtime, details|
            @output.puts "#{runtime.capitalize} skill: #{details.fetch("status")} (#{details.fetch("target")})"
          end
        end
        if payload["project"]
          project_status = payload.fetch("project").fetch(:status, payload.fetch("project")["status"])
          @output.puts "Project connection: #{project_status}"
        end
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
      json = @arguments.include?("--json")
      present_api_command(json:) do
        options = api_options!("prime")
        context = trusted_context(options[:start])
        response = PrimeClient.new(
          context:,
          credential_reader: CredentialReader.new(context:),
          http: @http_client
        ).call
        if options[:json]
          @output.puts JSON.generate(OutputSanitizer.serialize(prime_payload(context, response)))
        else
          print_prime(context, response)
        end
      end
    end

    def connect
      json = @arguments.include?("--json")
      present_api_command(json:, milestones: true) do
        options = api_options!("connect")
        connection = ProjectConnection.new(
          start: options[:start],
          environment: @environment,
          terminal: @terminal
        ).call
        result = onboard_context(connection.context)
        if options[:json]
          @output.puts JSON.generate(OutputSanitizer.serialize(onboarding_payload(connection.context, result).merge(
            "trust" => connection.trust_action
          )))
        else
          @output.puts "RailsPress project connected."
          @output.puts "Project: #{connection.context.manifest_path}"
          @output.puts "Host: #{connection.context.canonical_host}"
          @output.puts "Trust: #{connection.trust_action}"
          @output.puts "API token stored securely."
          @output.puts "Prime: RailsPress API #{result.prime_response.version}"
        end
      end
    end

    def onboard
      json = @arguments.include?("--json")
      present_api_command(json:, milestones: true) do
        options = api_options!("onboard")
        context = trusted_context(options[:start])
        result = onboard_context(context)
        if options[:json]
          @output.puts JSON.generate(OutputSanitizer.serialize(onboarding_payload(context, result)))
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

    def onboard_context(context)
      store = TokenStore.new(destination: context.canonical_token_path, home: context.home)
      reader = CredentialReader.new(context:)
      prime_client = PrimeClient.new(context:, http: @http_client)
      Onboarding.new(
        context:, input: @input, token_store: store, credential_reader: reader,
        http: @http_client, prime_client:
      ).call
    end

    def onboarding_payload(context, result)
      payload = {
        "status" => "ok", "manifest_path" => context.manifest_path,
        "host" => context.canonical_host, "api_base" => context.canonical_api_base,
        "stored" => true, "prime" => { "version" => result.prime_response.version }
      }
      key_status = result.prime_response.key&.fetch("status", nil)
      payload["prime"]["key_status"] = key_status if key_status
      payload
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
        details: {
          "project" => result.payload,
          "normalized" => {
            "host" => result.context&.canonical_host,
            "api_base" => result.context&.canonical_api_base,
            "token_path" => result.context&.canonical_token_path
          }.compact
        }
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
        @output.puts JSON.generate(OutputSanitizer.serialize(payload))
      else
        print_human_api_error(exception)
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
      @output.puts "Host: #{OutputSanitizer.display(context.canonical_host)}"
      if response.key
        label = [response.key["status"], response.key["name"] && "(#{response.key["name"]})"].compact.join(" ")
        label = OutputSanitizer.display(label)
        @output.puts "Key: #{label}"
      end
      @output.puts "Default post status: #{response.default_post_status}"
      @output.puts "Publishing requires explicit status: #{response.publishing_explicit? ? "yes" : "no"}"
      posts = response.normalized_capabilities.fetch("posts").select { |_name, enabled| enabled == true }.keys
      @output.puts "Posts: #{posts.map { |name| OutputSanitizer.display(name) }.join(", ")}" unless posts.empty?
      optional = response.normalized_capabilities.except("posts").filter_map do |name, capabilities|
        enabled = capabilities.select { |_capability, value| value == true }.keys
        "#{OutputSanitizer.display(name)} (#{enabled.map { |item| OutputSanitizer.display(item) }.join(", ")})" unless enabled.empty?
      end
      @output.puts "Optional capabilities: #{optional.join("; ")}" unless optional.empty?
    end

    def print_human_api_error(exception)
      @error.puts "railspress-agent: #{OutputSanitizer.display(exception.message)}"
      normalized = exception.details["normalized"]
      return unless normalized.is_a?(Hash) && normalized.any?

      @error.puts "Host: #{OutputSanitizer.display(normalized["host"])}" if normalized["host"]
      @error.puts "API base: #{OutputSanitizer.display(normalized["api_base"])}" if normalized["api_base"]
      @error.puts "Token path: #{OutputSanitizer.display(normalized["token_path"])}" if normalized["token_path"]
      @error.puts "Review these values, then run: railspress-agent config trust --start DIR"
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
      print_install_summary unless options[:dry_run]
    end

    def print_install_summary
      payload = @lifecycle.doctor
      installed = payload.fetch("adapters").select { |_runtime, details| details.fetch("status") == "ok" }.keys
      @output.puts "RailsPress CLI: #{@paths.shim}"
      if installed.empty?
        @output.puts "Coding-agent skills: none detected; install one later with railspress-agent install codex|claude|all"
      else
        @output.puts "Coding-agent skills: #{installed.map(&:capitalize).join(", ")}"
      end
      @output.puts "Next: run railspress-agent connect from your publishing project."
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
