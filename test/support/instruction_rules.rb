# frozen_string_literal: true

module InstructionRules
  REQUIRED_SKILL_RULES = {
    manifest_discovery: /RAILSPRESS\.md/i,
    rails_app_fallback: /ask.+Rails app|Where is the Rails application/i,
    prime_before_writes: %r{/prime}i,
    stable_prime_command: /railspress-agent.+prime.+--json/i,
    stable_onboard_command: /railspress-agent.+onboard.+--json/i,
    drafts_by_default: /draft.+default|default.+draft/i,
    explicit_publish: /publish.+explicit|explicit.+publish/i,
    transient_bootstrap: /bootstrap.+transient|transient.+bootstrap/i,
    persist_api_only: /persist only.+API|only.+API.+persist/i,
    runtime_api_token: /RAILSPRESS_TOKEN/,
    manifest_token_file: /token_file/i,
    no_full_token_logging: /(?:never|do not).+(?:print|log).+token/i,
    local_trust_binding: /trust binding|trust-project-config/i,
    explicit_trust_approval: /explicit.+approval|approval.+explicit/i,
    https_transport: /HTTPS.+loopback|loopback.+HTTPS/im,
    no_authenticated_redirects: /(?:never|do not).+(?:forward|follow).+(?:redirect|Authorization)|redirect.+(?:never|do not).+(?:forward|follow|Authorization)/im
  }.freeze

  FORBIDDEN_SKILL_RULES = {
    personal_site: /karenhoa/i,
    per_site_token_variable: /RAILSPRESS_(?:KARENHOA|EXAMPLE|SITE|BLOG|MY_COMPANY)_TOKEN/,
    legacy_flat_file: /~\/\.railspress_token/,
    shell_source_credentials: /(?:^|\n)\s*\.\s+.*railspress_token/
  }.freeze

  CANONICAL_PROTOCOL_RULES = {
    content_formats: /content_formats|content formats/i,
    inline_assets: /post_assets|post assets/i,
    galleries: /gallery_images|gallery images/i,
    import_non_idempotency: /imports?.+(?:not idempotent|non-idempotent)|(?:not idempotent|non-idempotent).+imports?/im,
    import_unknown_outcome: /import.+(?:timeout|unknown).+(?:inspect|retry)|(?:timeout|unknown).+import.+(?:inspect|retry)/im
  }.freeze

  def skill_paths
    %w[codex claude].map do |runtime|
      RailsPressTestSupport::ROOT.join("adapters", runtime, "railspress", "SKILL.md")
    end
  end

  def semantic_rule_results(text)
    REQUIRED_SKILL_RULES.transform_values { |pattern| text.match?(pattern) }
  end
end
