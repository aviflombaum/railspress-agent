# frozen_string_literal: true

module RailspressAgent
  ProjectConnectionResult = Data.define(:context, :trust_action)

  class ProjectConnection
    def initialize(start:, environment:, terminal: :auto)
      @start = start
      @environment = environment
      @terminal = terminal
    end

    def call
      validation = ProjectConfig.validate(@start, environment: @environment)
      raise_result!(validation) unless validation.exit_status.zero?
      refuse_existing_token!(validation.context)

      trust = ProjectConfig.check_trust(validation)
      return ProjectConnectionResult.new(context: trust.context, trust_action: "unchanged") if trust.exit_status.zero?
      raise_result!(trust) unless trust.exit_status == 5

      approve!(validation.context)
      trusted = ProjectConfig.trust(validation)
      raise_result!(trusted) unless trusted.exit_status.zero?

      ProjectConnectionResult.new(
        context: trusted.context,
        trust_action: trusted.payload.fetch(:action, trusted.payload["action"] || "created")
      )
    end

    private

    def refuse_existing_token!(context)
      path = context.canonical_token_path
      return unless File.exist?(path) || File.symlink?(path)

      raise ConflictError.new(
        "API token already exists; connect never replaces an existing credential",
        exit_status: 5,
        code: "token_exists",
        details: normalized_details(context)
      )
    end

    def approve!(context)
      terminal = terminal_io(context)
      terminal.puts "RailsPress project connection:"
      terminal.puts "  Host: #{OutputSanitizer.display(context.canonical_host)}"
      terminal.puts "  API base: #{OutputSanitizer.display(context.canonical_api_base)}"
      terminal.puts "  Token path: #{OutputSanitizer.display(context.canonical_token_path)}"
      terminal.write("Trust this connection on this computer? [y/N] ")
      terminal.flush
      answer = terminal.gets(32)
      return if %w[y yes].include?(answer.to_s.strip.downcase)

      raise Error.new(
        "project connection was not approved",
        exit_status: 5,
        code: "approval_declined",
        details: normalized_details(context)
      )
    ensure
      terminal.close if @terminal == :auto && terminal
    end

    def terminal_io(context)
      unless @terminal == :auto
        return @terminal if %i[write puts flush gets].all? { |message| @terminal.respond_to?(message) }
        raise approval_required(context)
      end

      File.open("/dev/tty", "r+")
    rescue SystemCallError
      raise approval_required(context)
    end

    def approval_required(context)
      Error.new(
        "first use requires an interactive trust approval; run connect from a terminal",
        exit_status: 5,
        code: "approval_required",
        details: normalized_details(context)
      )
    end

    def raise_result!(result)
      status = result.payload.fetch(:status, result.payload["status"] || "project_config")
      message = Array(result.payload[:errors] || result.payload["errors"]).first || "project configuration is #{status}"
      raise Error.new(
        message,
        exit_status: result.exit_status,
        code: status.to_s,
        details: result.context ? normalized_details(result.context).merge("project" => result.payload) : { "project" => result.payload }
      )
    end

    def normalized_details(context)
      {
        "normalized" => {
          "host" => context.canonical_host,
          "api_base" => context.canonical_api_base,
          "token_path" => context.canonical_token_path
        }
      }
    end
  end
end
