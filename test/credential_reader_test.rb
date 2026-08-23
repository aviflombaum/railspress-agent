# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/railspress_agent"

class CredentialReaderTest < Minitest::Test
  def test_reads_a_private_owned_single_link_api_token
    with_context do |context, token_path|
      write_token(token_path)
      token = RailspressAgent::CredentialReader.new(context:).read
      assert_secret_equal api_token, token
    end
  end

  def test_rejects_unsafe_modes_symlinks_hardlinks_bootstrap_and_multiline
    with_context do |context, token_path|
      write_token(token_path)
      token_path.chmod(0o640)
      assert_invalid(context)

      token_path.chmod(0o600)
      link = token_path.dirname.join("hardlink")
      File.link(token_path, link)
      assert_invalid(context)
      link.unlink

      token_path.write("#{bootstrap_token}\n")
      token_path.chmod(0o600)
      assert_invalid(context)

      token_path.write("#{api_token}\ntrailing\n")
      assert_invalid(context)

      token_path.unlink
      outside = token_path.dirname.join("outside")
      outside.write("#{api_token}\n")
      outside.chmod(0o600)
      token_path.make_symlink(outside)
      assert_invalid(context)
    end
  end

  def test_rejects_non_private_managed_parent
    with_context do |context, token_path|
      write_token(token_path)
      token_path.dirname.chmod(0o755)
      assert_invalid(context)
    end
  end

  def test_rejects_a_target_changed_between_lstat_and_open
    with_context do |context, token_path|
      write_token(token_path)
      replacement = token_path.dirname.join("replacement")
      replacement.write("#{api_token("replacement")}\n")
      replacement.chmod(0o600)
      original = File.method(:open)
      swapped = false
      opener = lambda do |path, *arguments, &block|
        if path.to_s == token_path.to_s && !swapped
          swapped = true
          token_path.rename(token_path.dirname.join("original"))
          replacement.rename(token_path)
        end
        original.call(path, *arguments, &block)
      end

      File.stub(:open, opener) { assert_invalid(context) }
    end
  end

  private

  def with_context
    with_isolated_home do |home|
      project = home.join("project").tap(&:mkpath)
      write_manifest(project)
      validation = RailspressAgent::ProjectConfig.validate(project.to_s, environment: sanitized_environment(home:))
      token_path = Pathname(validation.context.canonical_token_path)
      token_path.dirname.mkpath
      home.join(".railspress").chmod(0o700)
      token_path.dirname.chmod(0o700)
      yield validation.context, token_path
    ensure
      token_path&.dirname&.chmod(0o700) if token_path&.dirname&.exist?
    end
  end

  def write_token(path)
    path.write("#{api_token}\n")
    path.chmod(0o600)
  end

  def assert_invalid(context)
    error = assert_raises(RailspressAgent::CredentialError) do
      RailspressAgent::CredentialReader.new(context:).read
    end
    refute_match TOKEN_PATTERN, error.message
  end
end
