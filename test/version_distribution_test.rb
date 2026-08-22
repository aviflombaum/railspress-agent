# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/railspress_agent"

class VersionDistributionTest < Minitest::Test
  def test_runtime_version_matches_distribution_version_file
    assert_equal ROOT.join("VERSION").read.strip, RailspressAgent::VERSION
  end

  def test_semantic_version_contract
    %w[0.1.0 1.0.0 10.20.30 1.0.0-alpha 1.0.0-alpha.1 1.0.0-0A 1.0.0+build.01 1.0.0-rc.1+build.5].each do |version|
      assert RailspressAgent.valid_version?(version), "expected valid SemVer: #{version}"
    end

    [nil, "", "v1.0.0", "1", "1.0", "01.0.0", "1.01.0", "1.0.01", "1.0.0-01",
      "1.0.0-alpha..1", "1.0.0+", "1.0.0+build..1", "1.0.0\n", " 1.0.0", "1.0.0-💎", "1.0.0-#{"a" * 129}"].each do |version|
      refute RailspressAgent.valid_version?(version), "expected invalid SemVer: #{version.inspect}"
    end
  end

  def test_stability_and_major_version_helpers
    assert RailspressAgent.stable_version?("2.3.4+build.1")
    refute RailspressAgent.stable_version?("2.3.4-rc.1")
    assert_equal 2, RailspressAgent.version_major("2.3.4")
    assert_nil RailspressAgent.version_major("v2.3.4")
  end

  def test_distribution_derives_pinned_release_names_and_urls
    distribution = RailspressAgent::Distribution

    assert_equal "v1.2.3", distribution.release_tag("1.2.3")
    assert_equal "railspress-agent-1.2.3", distribution.archive_root("1.2.3")
    assert_equal "https://github.com/example/agent/releases/download/v1.2.3/railspress-agent.tar.gz",
      distribution.archive_url("1.2.3", repository: "example/agent")
    assert_equal "https://github.com/example/agent/releases/download/v1.2.3/SHA256SUMS",
      distribution.checksums_url("1.2.3", repository: "example/agent")
  end

  def test_bootstrap_and_public_docs_match_authoritative_distribution_constants
    installer = ROOT.join("install.sh").read
    distribution = RailspressAgent::Distribution
    assert_includes installer, %(PRODUCT="#{distribution.const_get(:PRODUCT)}")
    assert_includes installer, %(REPOSITORY="#{distribution.const_get(:REPOSITORY)}")
    assert_includes installer, %(GITHUB_ORIGIN="#{distribution.const_get(:GITHUB_ORIGIN)}")
    assert_includes installer, %(ARCHIVE_NAME="#{distribution.const_get(:ARCHIVE_NAME)}")
    assert_includes installer, %(CHECKSUMS_NAME="#{distribution.const_get(:CHECKSUMS_NAME)}")
    assert_includes installer, %(MINIMUM_RUBY="#{distribution.const_get(:MINIMUM_RUBY)}")
    assert_includes installer, %(MINIMUM_CURL="#{distribution.const_get(:MINIMUM_CURL)}")
    assert_includes ROOT.join("README.md").read, distribution.const_get(:PUBLIC_INSTALLER_URL)
    assert_includes ROOT.join("README.md").read, "--version #{RailspressAgent::VERSION}"
    assert_includes ROOT.join("docs/installation.md").read, "--version #{RailspressAgent::VERSION}"
  end

  def test_distribution_rejects_unsafe_versions_repositories_and_commits
    assert_error_code("invalid_version") { RailspressAgent::Distribution.release_tag("latest") }
    ["owner", "owner/repo/extra", "../owner/repo", "owner/repo?x=1", "owner//repo", "owner/..", "a/#{"b" * 141}"].each do |repository|
      assert_error_code("invalid_repository") { RailspressAgent::Distribution.validate_repository!(repository) }
    end
    assert_error_code("invalid_release") { RailspressAgent::Distribution.validate_commit!("deadbeef") }
    assert_equal "a" * 40, RailspressAgent::Distribution.validate_commit!("a" * 40)
  end

  private

  def assert_error_code(code)
    error = assert_raises(RailspressAgent::Error) { yield }
    assert_equal code, error.code
  end
end
