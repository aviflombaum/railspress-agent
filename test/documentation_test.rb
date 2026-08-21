# frozen_string_literal: true

require_relative "test_helper"

class DocumentationTest < Minitest::Test
  MARKDOWN_LINK = /\[[^\]]*\]\(([^)]+)\)/

  def markdown_files
    ROOT.glob("{README.md,AGENTS.md,docs/**/*.md,adapters/**/*.md,templates/**/*.md}").select(&:file?)
  end

  def test_internal_markdown_links_resolve
    markdown_files.each do |document|
      document.read.scan(MARKDOWN_LINK).flatten.each do |target|
        target = target.strip.delete_prefix("<").delete_suffix(">")
        next if target.empty? || target.start_with?("#")
        next if target.match?(%r{\A(?:https?|mailto):})

        relative_path = target.split("#", 2).first
        next if relative_path.empty? || relative_path.include?("{")

        resolved = document.dirname.join(URI.decode_www_form_component(relative_path)).cleanpath
        assert resolved.exist?, "broken link in #{document.relative_path_from(ROOT)}: #{target}"
      end
    end
  end

  def test_readme_inventory_names_every_packaged_component
    readme = ROOT.join("README.md").read
    required = [
      "AGENTS.md",
      "docs/agent-protocol.md",
      "docs/project-configuration.md",
      "docs/credentials.md",
      "docs/bootstrap.md",
      "adapters/codex/railspress/SKILL.md",
      "adapters/claude/railspress/SKILL.md",
      "scripts/store-token",
      "scripts/check-project-config",
      "scripts/trust-project-config"
    ]

    required.each { |path| assert_includes readme, path, "README inventory is missing #{path}" }
  end

  def test_manifest_template_is_configuration_only
    templates = ROOT.glob("templates/**/RAILSPRESS.md") + [ROOT.join("templates", "RAILSPRESS.md")]
    templates = templates.select(&:exist?).uniq
    refute_empty templates, "a safe RAILSPRESS.md template must be packaged"

    templates.each do |template|
      text = template.read
      assert_match(/host:/, text)
      assert_match(/api_base:/, text)
      assert_match(/token_file:/, text)
      refute_match(/^\s*(?:token|api_key|bootstrap_token):/i, text)
      refute text.match?(TOKEN_PATTERN), "token-shaped secret found in #{template.relative_path_from(ROOT)}"
    end
  end

  def test_release_documentation_requires_the_full_suite
    documents = ROOT.glob("docs/**/*.md").map(&:read).join("\n")
    assert_match(/release checklist/i, documents)
    assert_match(/(?:rake test:all|rake test:contract)/, documents)
  end
end
