# frozen_string_literal: true

module InstallerContract
  def runtime
    raise NotImplementedError
  end

  def installer
    RailsPressTestSupport::ROOT.join("scripts", "install-#{runtime}")
  end

  def adapter
    RailsPressTestSupport::ROOT.join("adapters", runtime, "railspress")
  end

  def home_variable
    "#{runtime.upcase}_HOME"
  end

  def install(home, runtime_home)
    run_command(installer, home:, env: {home_variable => runtime_home})
  end

  def test_installs_a_readable_skill_symlink_and_is_idempotent
    with_isolated_home do |home|
      runtime_home = home.join("runtime home with spaces")
      target = runtime_home.join("skills", "railspress")

      2.times do
        result = install(home, runtime_home)
        assert result.success?, result.stderr
        assert target.symlink?
        assert_equal adapter.to_s, target.readlink.to_s
        assert target.join("SKILL.md").readable?
        assert_includes result.stdout, target.to_s
        assert_includes result.stdout, adapter.to_s
        assert_no_secret_output result
      end
    end
  end

  def test_concurrent_installs_are_idempotent_and_never_replace_the_target
    with_isolated_home do |home|
      runtime_home = home.join("runtime")
      results = 8.times.map do
        Thread.new { install(home, runtime_home) }
      end.map(&:value)
      target = runtime_home.join("skills", "railspress")

      results.each do |result|
        assert result.success?, result.stderr
        assert_no_secret_output result
      end
      assert target.symlink?
      assert_equal adapter.to_s, target.readlink.to_s
    end
  end

  def test_refuses_and_preserves_an_existing_non_symlink
    with_isolated_home do |home|
      runtime_home = home.join("runtime")
      target = runtime_home.join("skills", "railspress")
      target.mkpath
      marker = target.join("user-content")
      marker.write("preserve me")

      result = install(home, runtime_home)

      refute result.success?
      assert_equal "preserve me", marker.read
      refute target.symlink?
    end
  end

  def test_refuses_and_preserves_an_external_symlink
    with_isolated_home do |home|
      runtime_home = home.join("runtime")
      target = runtime_home.join("skills", "railspress")
      external = home.join("someone-elses-skill")
      external.mkpath
      target.dirname.mkpath
      target.make_symlink(external)

      result = install(home, runtime_home)

      refute result.success?
      assert target.symlink?
      assert_equal external.to_s, target.readlink.to_s
    end
  end

  def test_refuses_and_preserves_a_broken_repository_owned_symlink
    with_isolated_home do |home|
      runtime_home = home.join("runtime")
      target = runtime_home.join("skills", "railspress")
      target.dirname.mkpath
      target.make_symlink(RailsPressTestSupport::ROOT.join("adapters", runtime, "missing"))
      refute target.exist?

      result = install(home, runtime_home)

      refute result.success?
      assert target.symlink?
      assert_equal RailsPressTestSupport::ROOT.join("adapters", runtime, "missing").to_s,
        target.readlink.to_s
    end
  end

  def test_refuses_and_preserves_a_different_repository_owned_symlink
    with_isolated_home do |home|
      runtime_home = home.join("runtime")
      target = runtime_home.join("skills", "railspress")
      existing = RailsPressTestSupport::ROOT.join("adapters", runtime)
      target.dirname.mkpath
      target.make_symlink(existing)

      result = install(home, runtime_home)

      refute result.success?
      assert target.symlink?
      assert_equal existing.to_s, target.readlink.to_s
    end
  end
end
