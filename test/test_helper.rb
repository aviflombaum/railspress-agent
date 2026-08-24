# frozen_string_literal: true

require "json"
require "digest"
require "minitest/autorun"
require "open3"
require "pathname"
require "tmpdir"
require "uri"
require "yaml"

module RailsPressTestSupport
  ROOT = Pathname(__dir__).join("..").expand_path.freeze
  SENSITIVE_ENV_PATTERN = /\A(?:RAILSPRESS_.+|CODEX_HOME|CLAUDE_HOME)\z/
  TOKEN_PATTERN = /\brp(?:b)?_[a-z0-9_]+_[a-f0-9]{12}_[a-f0-9]{64}\b/i

  CommandResult = Data.define(:stdout, :stderr, :status, :secret_leaked) do
    def success? = status.success?
  end

  def api_token(label = "test")
    ["rp", label, "a" * 12, "b" * 64].join("_")
  end

  def bootstrap_token(label = "test")
    ["rpb", label, "c" * 12, "d" * 64].join("_")
  end

  def redacted(value)
    value.to_s.gsub(TOKEN_PATTERN, "[REDACTED]")
  end

  def sanitized_environment(home:, extra: {})
    inherited = ENV.to_h.reject { |key, _| key.match?(SENSITIVE_ENV_PATTERN) }
    overrides = extra.to_h { |key, value| [key.to_s, value.nil? ? nil : value.to_s] }
    inherited.merge(
      "HOME" => home.to_s,
      "PATH" => ENV.fetch("PATH"),
      "LC_ALL" => "C",
      "LANG" => "C",
      **overrides
    )
  end

  def run_command(*command, home:, stdin: "", env: {}, chdir: ROOT)
    # Subprocess tests are unattended unless a test explicitly opts back into
    # interactive behavior. Otherwise an installer can discover the
    # developer's controlling terminal through /dev/tty and block the suite.
    command_environment = {"CI" => "true"}.merge(env)
    stdout, stderr, status = Open3.capture3(
      sanitized_environment(home:, extra: command_environment),
      *command.map(&:to_s),
      stdin_data: stdin,
      chdir: chdir.to_s
    )
    leaked = [stdout, stderr].any? { |stream| stream.match?(TOKEN_PATTERN) }
    CommandResult.new(redacted(stdout), redacted(stderr), status, leaked)
  rescue StandardError => error
    flunk("command failed to execute: #{redacted(error.message)}")
  end

  def with_isolated_home
    Dir.mktmpdir("railspress-agent-test-") do |directory|
      home = Pathname(directory)
      before = snapshot_real_railspress_state
      yield home
      assert_equal before, snapshot_real_railspress_state,
        "test modified RailsPress state under the developer HOME"
    end
  end

  def snapshot_real_railspress_state
    roots = [
      Pathname(Dir.home).join(".railspress"),
      Pathname(Dir.home).join(".codex", "skills", "railspress"),
      Pathname(Dir.home).join(".claude", "skills", "railspress")
    ]

    roots.to_h do |root|
      entries = if root.exist? || root.symlink?
        [root, *root.glob("**/*", File::FNM_DOTMATCH)].uniq.sort.map do |path|
          stat = path.lstat
          [path.relative_path_from(root).to_s, stat.ftype, stat.mode & 0o777, stat.size, path.symlink? ? path.readlink.to_s : nil]
        end
      else
        []
      end
      [root.to_s, entries]
    end
  end

  def write_manifest(directory, host: "https://blog.example.test", api_base: nil, token_file: nil, extra: "")
    api_base ||= "#{host}/railspress/api/v1"
    token_file ||= "$HOME/.railspress/tokens/blog.example.test"
    path = Pathname(directory).join("RAILSPRESS.md")
    path.dirname.mkpath
    path.write(<<~MARKDOWN)
      ---
      railspress:
        host: #{host}
        api_base: #{api_base}
        token_file: #{token_file}
      #{extra}---

      # RailsPress

      This file contains configuration, never credentials.
    MARKDOWN
    path
  end

  def parse_json_fixture(name)
    JSON.parse(ROOT.join("test", "fixtures", "api", name).read)
  end

  def assert_no_secret_output(result)
    combined = "#{result.stdout}\n#{result.stderr}"
    refute_match TOKEN_PATTERN, combined
    refute_includes combined, "Authorization: Bearer"
    refute result.secret_leaked, "subprocess emitted a token-shaped secret (redacted from failure output)"
  end

  def assert_secret_equal(expected, actual, message = "secret value differs")
    assert_equal Digest::SHA256.hexdigest(expected), Digest::SHA256.hexdigest(actual), message
  end

  def assert_mode(expected, path)
    assert_equal expected, Pathname(path).stat.mode & 0o777,
      "expected #{path} to have mode #{format('%04o', expected)}"
  end
end

class Minitest::Test
  include RailsPressTestSupport
end
