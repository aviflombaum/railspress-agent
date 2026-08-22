# frozen_string_literal: true

require "json"
require "optparse"
require "tmpdir"

module RailspressAgent
  class CLI
    USAGE = <<~TEXT
      Usage: railspress-agent COMMAND [OPTIONS]

      Commands:
        version
        help [COMMAND]
        install codex|claude|all [--source PATH] [--dry-run]
        migrate-source-install codex|claude|all [--dry-run]
        doctor [--start DIR] [--json]
        update [--version VERSION] [--dry-run]
        rollback [VERSION] [--dry-run]
        uninstall [codex|claude|all] [--dry-run]
        config check [--start DIR]
        config trust [--start DIR] [--replace]
        token store TOKEN_FILE
    TEXT

    def initialize(arguments, environment: ENV, input: $stdin, output: $stdout, error: $stderr)
      @arguments = arguments.dup
      @environment = environment
      @input = input
      @output = output
      @error = error
      @paths = Paths.new(environment:)
      @lifecycle = Lifecycle.new(paths: @paths, environment:, output:)
    end

    def run
      command = @arguments.shift
      case command
      when "version" then version
      when "help", "--help", "-h", nil then help
      when "install" then install
      when "migrate-source-install" then migrate_source
      when "doctor" then doctor
      when "update" then update
      when "rollback" then rollback
      when "uninstall" then uninstall
      when "config" then config
      when "token" then token
      when "internal-install-archive" then internal_install_archive
      else
        raise UsageError.new("unknown command: #{command}\n#{USAGE}", exit_status: 64, code: "usage")
      end
      0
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
      options = { dry_run: false, source: nil }
      parser = OptionParser.new do |opts|
        opts.on("--source PATH") { |value| options[:source] = value }
        opts.on("--dry-run") { options[:dry_run] = true }
      end
      parser.parse!(@arguments)
      ensure_no_arguments!
      if options[:source]
        @lifecycle.install_source(selection, checkout: options[:source], dry_run: options[:dry_run])
      else
        @lifecycle.install_adapters(selection, dry_run: options[:dry_run])
      end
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
      project_config = File.expand_path("../../scripts/lib/project_config", __dir__)
      require project_config
      parsed = RailsPressProjectConfig.parse_start(
        @arguments,
        usage: "usage: railspress-agent config #{action} [--start DIR]#{action == "trust" ? " [--replace]" : ""}",
        allow_replace: action == "trust"
      )
      result = if parsed.is_a?(RailsPressProjectConfig::Result)
        parsed
      else
        start, replace = parsed
        validation = RailsPressProjectConfig.validate(start, environment: @environment)
        action == "trust" ? RailsPressProjectConfig.trust(validation, replace:) : RailsPressProjectConfig.check_trust(validation)
      end
      @output.puts JSON.generate(result.payload)
      raise Error.new("project configuration command failed", exit_status: result.exit_status, code: "project_config") unless result.exit_status.zero?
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

    def internal_install_archive
      options = { version: nil, sha256: nil, selection: "all", dry_run: false }
      archive = @arguments.shift
      parser = OptionParser.new do |opts|
        opts.on("--version VERSION") { |value| options[:version] = value }
        opts.on("--sha256 SHA256") { |value| options[:sha256] = value }
        opts.on("--adapters VALUE") { |value| options[:selection] = value == "none" ? [] : value }
        opts.on("--dry-run") { options[:dry_run] = true }
      end
      parser.parse!(@arguments)
      ensure_no_arguments!
      unless archive && options[:version] && options[:sha256]
        raise UsageError.new("internal archive install requires archive, version, and sha256", exit_status: 64, code: "usage")
      end
      @lifecycle.install_archive(archive:, version: options[:version], sha256: options[:sha256], selection: options[:selection], dry_run: options[:dry_run])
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
