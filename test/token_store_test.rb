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

  def test_operations_restore_the_process_umask
    with_isolated_home do |home|
      destination = home.join(".railspress/tokens/site")
      store = RailspressAgent::TokenStore.new(destination:, home:)
      original = File.umask
      File.umask(original)

      store.preflight!(require_missing: true)
      assert_equal original, current_umask

      store.write(api_token, require_missing: true)
      assert_equal original, current_umask
    end
  end

  def test_workflow_lock_is_private_and_rechecks_work_after_waiting
    with_isolated_home do |home|
      destination = home.join(".railspress/tokens/site")
      store = RailspressAgent::TokenStore.new(destination:, home:)

      store.with_workflow_lock do
        lock = home.join(".railspress/locks").children.fetch(0)
        assert_mode 0o600, lock
        assert lock.file?
      end
    end
  end

  def test_late_durability_failure_reports_that_the_token_was_published
    with_isolated_home do |home|
      destination = home.join(".railspress/tokens/site")
      store = RailspressAgent::TokenStore.new(destination:, home:)
      error = store.stub(:fsync_directory, ->(*) { raise Errno::EIO }) do
        assert_raises(RailspressAgent::Error) do
          store.write(api_token, require_missing: true)
        end
      end

      assert_equal true, error.details.fetch("published")
      assert_secret_equal api_token, destination.read.strip
    end
  end

  def test_cleanup_failure_does_not_mask_the_primary_typed_error
    with_isolated_home do |home|
      destination = home.join(".railspress/tokens/site")
      store = RailspressAgent::TokenStore.new(destination:, home:)
      error = File.stub(:chmod, ->(*) { raise Errno::EPERM }) do
        File.stub(:unlink, ->(*) { raise Errno::EACCES }) do
          assert_raises(RailspressAgent::Error) { store.write(api_token) }
        end
      end

      assert_equal "token_write_failed", error.code
    end
  end

  def test_workflow_lock_excludes_another_process_for_the_same_destination
    skip "fork is required for the cross-process lock contract" unless Process.respond_to?(:fork)

    with_isolated_home do |home|
      destination = home.join(".railspress/tokens/site")
      store = RailspressAgent::TokenStore.new(destination:, home:)
      ready_reader, ready_writer = IO.pipe
      release_reader, release_writer = IO.pipe
      pid = fork do
        ready_reader.close
        release_writer.close
        store.with_workflow_lock do
          ready_writer.write("1")
          ready_writer.close
          release_reader.read(1)
        end
        exit! 0
      end
      ready_writer.close
      release_reader.close
      ready_reader.read(1)

      lock_path = home.join(".railspress/locks").children.fetch(0)
      File.open(lock_path, File::RDWR) do |lock|
        assert_equal false, lock.flock(File::LOCK_EX | File::LOCK_NB)
      end
    ensure
      release_writer&.write("1")
      release_writer&.close
      ready_reader&.close
      Process.wait(pid) if pid
    end
  end

  private

  def current_umask
    value = File.umask
    File.umask(value)
    value
  end
end
