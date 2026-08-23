# frozen_string_literal: true

require_relative "../test_helper"

class LocalEngineContractTest < Minitest::Test
  def engine_path
    explicit = ENV["RAILSPRESS_ENGINE_PATH"]
    return Pathname(explicit).expand_path if explicit && !explicit.empty?

    ROOT.join("..", "railspress-engine", "railspress").expand_path
  end

  def setup
    skip "local RailsPress engine source not available (set RAILSPRESS_ENGINE_PATH)" unless engine_path.directory?
  end

  def contract
    @contract ||= JSON.parse(ROOT.join("test", "fixtures", "engine_contract.json").read)
  end

  def test_audited_engine_version_and_commit
    version_source = engine_path.join("lib", "railspress", "version.rb").read
    unless allow_unpinned_engine?
      assert_match(/VERSION\s*=\s*["']#{Regexp.escape(contract.fetch('version'))}["']/, version_source)
    end

    stdout, status = Open3.capture2("git", "rev-parse", "HEAD", chdir: engine_path.to_s)
    assert status.success?
    unless allow_unpinned_engine?
      assert_equal contract.fetch("commit"), stdout.strip,
        "local engine moved; perform the release audit and intentionally update engine_contract.json"
    end

    compatibility_document = ROOT.join("docs", "api-compatibility.md").read
    assert_includes compatibility_document, contract.fetch("version")
    assert_includes compatibility_document, contract.fetch("commit")
  end

  def test_prime_source_retains_required_v1_contract_markers
    source = engine_path.join("app", "controllers", "railspress", "api", "v1", "prime_controller.rb").read

    assert_match(/version:\s*["']v1["']/, source)
    assert_match(/post_status:\s*["']draft["']/, source)
    assert_match(/publish_with_explicit_status:\s*true/, source)
    contract.fetch("required_prime_capabilities").each do |key|
      assert_match(/\b#{Regexp.escape(key)}:/, source, "prime capability #{key} disappeared")
    end
    contract.fetch("required_prime_endpoints").each do |key|
      assert_match(/\b#{Regexp.escape(key)}:/, source, "prime endpoint #{key} disappeared")
    end
  end

  def test_routes_and_request_specs_cover_the_integration_seam
    routes = engine_path.join("config", "routes.rb").read
    assert_match(/resource :prime/, routes)
    assert_match(/post :exchange/, routes)
    assert_match(/resources :post_imports/, routes)
    assert_match(/resources :post_assets/, routes)
    assert_match(/resources :gallery_images/, routes)

    required_specs = %w[prime_spec.rb agent_key_exchanges_spec.rb post_assets_spec.rb post_imports_spec.rb]
    spec_root = engine_path.join("spec", "requests", "railspress", "api", "v1")
    required_specs.each do |filename|
      assert spec_root.join(filename).file?, "engine request contract missing #{filename}"
    end
  end

  def test_engine_documentation_records_non_idempotent_imports
    imports = engine_path.join("docs", "api", "post_imports.md").read
    assert_match(/not idempotent/i, imports)
    assert_match(/before retrying.+inspect/im, imports)
  end

  private

  def allow_unpinned_engine?
    ENV["RAILSPRESS_ENGINE_ALLOW_UNPINNED"] == "1"
  end
end
