# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/railspress_agent"

class TokenStoreTest < Minitest::Test
  def test_preflight_does_not_create_destination_and_write_is_no_replace
    with_isolated_home do |home|
      destination = home.join(".railspress/tokens/site")
      store = RailspressAgent::TokenStore.new(destination:, home:)
      assert store.preflight!(require_missing: true)
      refute destination.exist?

      destination.write("sentinel")
      error = assert_raises(RailspressAgent::TokenExistsError) do
        store.write(api_token, require_missing: true)
      end
      assert_equal "token_exists", error.code
      assert_equal "sentinel", destination.read
    end
  end

  def test_compatibility_mode_replaces_existing_owned_regular_file
    with_isolated_home do |home|
      destination = home.join(".railspress/tokens/site")
      destination.dirname.mkpath
      destination.write("#{api_token("old")}\n")
      destination.chmod(0o600)
      old_inode = destination.stat.ino

      store = RailspressAgent::TokenStore.new(destination:, home:)
      store.write(api_token("new"))

      assert_secret_equal api_token("new"), destination.read.strip
      refute_equal old_inode, destination.stat.ino
      assert_mode 0o600, destination
    end
  end

  def test_no_replace_publication_loses_a_race_without_overwriting_winner
    with_isolated_home do |home|
      destination = home.join(".railspress/tokens/site")
      store = RailspressAgent::TokenStore.new(destination:, home:)
      store.preflight!(require_missing: true)
      original = File.method(:link)
      linker = lambda do |source, target|
        destination.write("winner")
        original.call(source, target)
      end

      error = File.stub(:link, linker) do
        assert_raises(RailspressAgent::TokenExistsError) do
          store.write(api_token, require_missing: true)
        end
      end
      assert_equal "token_exists", error.code
      assert_equal "winner", destination.read
    end
  end
end
