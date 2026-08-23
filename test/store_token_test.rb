# frozen_string_literal: true

require_relative "test_helper"

class StoreTokenTest < Minitest::Test
  SCRIPT = ROOT.join("scripts", "store-token").freeze

  def store(home, destination, input, env: {})
    run_command(SCRIPT, destination, home:, stdin: input, env:)
  end

  def test_stores_one_raw_api_token_with_private_permissions
    with_isolated_home do |home|
      token = api_token
      destination = home.join(".railspress", "tokens", "blog.example.test")

      result = store(home, destination, "#{token}\n")

      assert result.success?, result.stderr
      assert_secret_equal "#{token}\n", destination.read
      assert_mode 0o700, destination.dirname
      assert_mode 0o600, destination
      assert_no_secret_output result
      assert_includes result.stdout, destination.to_s
    end
  end

  def test_replaces_an_existing_token_atomically
    with_isolated_home do |home|
      destination = home.join(".railspress", "tokens", "site-a")
      destination.dirname.mkpath
      destination.write("#{api_token('old')}\n")
      old_inode = destination.stat.ino

      result = store(home, destination, "#{api_token('new')}\n")

      assert result.success?, result.stderr
      assert_secret_equal "#{api_token('new')}\n", destination.read
      refute_equal old_inode, destination.stat.ino, "replacement should use atomic rename, not in-place truncation"
      assert_empty destination.dirname.children.select { |path| path.basename.to_s.include?("tmp") }
    end
  end

  def test_failed_write_preserves_the_previous_token_and_cleans_up
    skip "permission failure cannot be induced while running as root" if Process.uid.zero?

    with_isolated_home do |home|
      destination = home.join(".railspress", "tokens", "site-a")
      destination.dirname.mkpath
      previous = "#{api_token('old')}\n"
      destination.write(previous)
      destination.dirname.chmod(0o500)

      result = store(home, destination, "#{api_token('new')}\n")

      refute result.success?
      assert_equal 4, result.status.exitstatus
      assert_secret_equal previous, destination.read
      assert_equal [destination.basename.to_s], destination.dirname.children.map { |path| path.basename.to_s }
    ensure
      destination.dirname.chmod(0o700) if destination&.dirname&.exist?
    end
  end

  def test_rejects_invalid_or_unsafe_inputs
    with_isolated_home do |home|
      destination = home.join(".railspress", "tokens", "site")
      invalid_inputs = [
        "", "\n", "not-a-token\n", "#{api_token}\ntrailing\n",
        "#{api_token} trailing\n", "#{bootstrap_token}\n"
      ]

      invalid_inputs.each do |input|
        result = store(home, destination, input)
        assert_equal 2, result.status.exitstatus, "unexpected status for invalid token input"
        refute destination.exist?
        assert_no_secret_output result
      end

      outside = home.join("elsewhere", "token")
      result = store(home, outside, "#{api_token}\n")
      assert_equal 3, result.status.exitstatus
      refute outside.exist?

      repository_local = ROOT.join("tmp", "token")
      result = store(home, repository_local, "#{api_token}\n")
      assert_equal 3, result.status.exitstatus
      refute repository_local.exist?
    end
  end

  def test_requires_exactly_one_destination
    with_isolated_home do |home|
      result = run_command(SCRIPT, home:, stdin: "#{api_token}\n")
      assert_equal 64, result.status.exitstatus
      assert_no_secret_output result
    end
  end

  def test_token_interface_is_stdin_only
    source = SCRIPT.read

    assert_match(/ARGV\.length\s*==\s*1/, source)
    assert_match(/TokenInput\.read\(STDIN,\s*type:\s*:api\)/, source)
    refute_match(/ARGV\.(?:fetch|\[)\(?1/, source,
      "the token must never be accepted as the second process argument")
  end

  def test_rejects_symlink_destination_and_parent_escape
    with_isolated_home do |home|
      token_root = home.join(".railspress", "tokens")
      token_root.mkpath
      outside = home.join("outside")
      outside.mkpath

      destination = token_root.join("linked-token")
      destination.make_symlink(outside.join("token"))
      result = store(home, destination, "#{api_token}\n")
      assert_equal 3, result.status.exitstatus
      refute outside.join("token").exist?

      parent_link = token_root.join("escape")
      parent_link.make_symlink(outside)
      result = store(home, parent_link.join("token"), "#{api_token}\n")
      assert_equal 3, result.status.exitstatus
      refute outside.join("token").exist?
    end
  end

  def test_site_destinations_are_isolated
    with_isolated_home do |home|
      first = home.join(".railspress", "tokens", "first")
      second = home.join(".railspress", "tokens", "second")

      assert store(home, first, "#{api_token('first')}\n").success?
      assert store(home, second, "#{api_token('second')}\n").success?

      assert_secret_equal "#{api_token('first')}\n", first.read
      assert_secret_equal "#{api_token('second')}\n", second.read
    end
  end

  def test_no_production_script_uses_the_legacy_default
    legacy = ["~", "/.railspress_token"].join
    scripts = ROOT.join("scripts").glob("*").select(&:file?)

    scripts.each do |script|
      refute_includes script.read, legacy, "#{script} must not use the legacy flat credential file"
    end
  end
end
