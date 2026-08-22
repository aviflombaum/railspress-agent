# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/railspress_agent"

class MetadataPathsTest < Minitest::Test
  def release_payload
    {
      "schema" => RailspressAgent::Distribution::SCHEMA_VERSION,
      "mode" => "release",
      "repository" => RailspressAgent::Distribution::REPOSITORY,
      "active" => "0.1.0",
      "previous" => nil,
      "versions" => ["0.1.0"],
      "adapters" => {}
    }
  end

  def test_metadata_is_private_round_trippable_and_contains_no_credentials
    with_isolated_home do |home|
      root = home.join(".railspress/agent")
      root.mkpath
      File.chmod(0o700, home.join(".railspress"))
      File.chmod(0o700, root)
      path = root.join("install.json")

      RailspressAgent::Metadata.write(path, release_payload)
      assert_equal release_payload, RailspressAgent::Metadata.read(path, expected_mode: "release")
      assert_mode 0o600, path

      unsafe = release_payload.merge("note" => api_token("metadata"))
      error = assert_raises(RailspressAgent::InvalidReleaseError) { RailspressAgent::Metadata.write(path, unsafe) }
      assert_equal "invalid_metadata", error.code
      assert_equal release_payload, RailspressAgent::Metadata.read(path)
    end
  end

  def test_metadata_rejects_repository_drift_symlinks_and_hard_links
    with_isolated_home do |home|
      root = home.join(".railspress/agent")
      root.mkpath
      File.chmod(0o700, home.join(".railspress"))
      File.chmod(0o700, root)
      path = root.join("install.json")

      drifted = release_payload.merge("repository" => "attacker/example")
      assert_raises(RailspressAgent::InvalidReleaseError) { RailspressAgent::Metadata.write(path, drifted) }

      target = root.join("target.json")
      target.write(JSON.generate(release_payload))
      target.chmod(0o600)
      File.symlink(target, path)
      assert_raises(RailspressAgent::UnsafePathError) { RailspressAgent::Metadata.read(path) }
      path.unlink

      File.link(target, path)
      assert_raises(RailspressAgent::UnsafePathError) { RailspressAgent::Metadata.read(path) }
    end
  end

  def test_release_root_refuses_a_git_checkout_without_mutation
    with_isolated_home do |home|
      environment = sanitized_environment(home:)
      paths = RailspressAgent::Paths.new(environment:)
      Pathname(paths.agent_root).join(".git").mkpath
      File.chmod(0o700, paths.railspress_root)
      File.chmod(0o700, paths.agent_root)
      sentinel = Pathname(paths.agent_root).join("source-sentinel")
      sentinel.write("preserve\n")

      error = assert_raises(RailspressAgent::ConflictError) { paths.ensure_application_directories! }
      assert_equal "source_checkout_conflict", error.code
      assert_equal "preserve\n", sentinel.read
    end
  end

  def test_home_must_be_present_absolute_existing_and_not_a_symlink
    assert_raises(RailspressAgent::UnsafePathError) { RailspressAgent::Paths.new(environment: {}) }
    assert_raises(RailspressAgent::UnsafePathError) { RailspressAgent::Paths.new(environment: { "HOME" => "relative" }) }
    assert_raises(RailspressAgent::UnsafePathError) { RailspressAgent::Paths.new(environment: { "HOME" => "/path/that/does/not/exist" }) }
    assert_raises(RailspressAgent::UnsafePathError) { RailspressAgent::Paths.new(environment: { "HOME" => "/tmp/bad\nhome" }) }

    Dir.mktmpdir("railspress-real-home-") do |real|
      Dir.mktmpdir("railspress-home-link-") do |parent|
        linked = File.join(parent, "home")
        File.symlink(real, linked)
        assert_raises(RailspressAgent::UnsafePathError) { RailspressAgent::Paths.new(environment: { "HOME" => linked }) }
      end
    end
  end
end
