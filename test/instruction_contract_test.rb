# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/instruction_rules"

class InstructionContractTest < Minitest::Test
  include InstructionRules

  def test_each_adapter_contains_stable_safety_and_discovery_semantics
    skill_paths.each do |path|
      text = path.read
      REQUIRED_SKILL_RULES.each do |name, pattern|
        assert_match pattern, text, "#{path} is missing the #{name} rule"
      end
      FORBIDDEN_SKILL_RULES.each do |name, pattern|
        refute_match pattern, text, "#{path} contains forbidden #{name} guidance"
      end
    end
  end

  def test_adapters_are_semantically_equivalent
    results = skill_paths.to_h { |path| [path.to_s, semantic_rule_results(path.read)] }
    baseline = results.values.first

    results.each do |path, rules|
      assert_equal baseline, rules, "adapter safety semantics drifted in #{path}"
    end
  end

  def test_canonical_protocol_covers_current_capabilities_and_import_safety
    canonical = [
      ROOT.join("docs", "agent-protocol.md"),
      ROOT.join("docs", "api-compatibility.md")
    ].select(&:exist?).map(&:read).join("\n")

    CANONICAL_PROTOCOL_RULES.each do |name, pattern|
      assert_match pattern, canonical, "canonical docs are missing #{name} guidance"
    end
  end

  def test_examples_do_not_encourage_printing_complete_tokens
    skill_paths.each do |path|
      text = path.read
      refute_match(/(?:echo|printf)\s+[^\n]*(?:RAILSPRESS_TOKEN|RAILSPRESS_BOOTSTRAP_TOKEN)/, text,
        "#{path} contains a command that may print a complete token")
      refute_match(/curl[^\n]+(?:--verbose|-v)\b/, text,
        "#{path} encourages verbose curl output that can expose authorization headers")
    end
  end
end
