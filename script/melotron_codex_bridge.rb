require_relative "../lib/melotron_codex_saga/bridge_server"
require_relative "../lib/melotron_codex_saga/app_server"

# Run on the host as the Codex desktop user, not in the Rails container.
# The existing daemon's authenticated ChatGPT session is used; no API key is read.
%w[OPENAI_API_KEY CODEX_API_KEY CENTRO_MCP_TOKEN].each { |name| ENV.delete(name) }
quota = MelotronCodexSaga::IncludedQuota.new(account: ENV["MELOTRON_CODEX_ACCOUNT"],
  verified: ENV["MELOTRON_CODEX_INCLUDED_VERIFIED"] == "1")
entity_enabled = ENV["MELOTRON_CODEX_ENTITY_RESEARCH_VERIFIED"] == "1"
entity_quota = MelotronCodexSaga::IncludedQuota.new(account: ENV["MELOTRON_CODEX_ACCOUNT"],
  verified: ENV["MELOTRON_CODEX_INCLUDED_VERIFIED"] == "1",
  allow_reported_null_secondary: entity_enabled && ENV["MELOTRON_CODEX_ENTITY_RESEARCH_NULL_SECONDARY_VERIFIED"] == "1")
surfaces = ENV.fetch("MELOTRON_CODEX_SECTION_DESIGN_SURFACES", "").split(",").map(&:strip).reject(&:empty?)
work_refs = ENV.fetch("MELOTRON_CODEX_WORK_DESIGN_PILOT", "").split(",").map(&:strip).reject(&:empty?)
context_refs = ENV.fetch("MELOTRON_CODEX_LUNA_CONTEXT_PILOT", "").split(",").map(&:strip).reject(&:empty?)
screen_research_refs = ENV.fetch("MELOTRON_CODEX_SCREEN_RESEARCH_PILOT", "").split(",").map(&:strip).reject(&:empty?)
research_ids = ENV.fetch("MELOTRON_CODEX_MUSIC_RESEARCH_PILOT", "").split(",").map(&:strip).reject(&:empty?)
begin
  journal = MelotronCodexSaga::DurableTurnJournal.new(ENV["MELOTRON_CODEX_TURN_JOURNAL"])
  journal.permit!
rescue MelotronCodexSaga::Unavailable
  warn "Melotron Codex bridge unavailable: reviewed durable turn journal required."
  exit 1
end
provider = MelotronCodexSaga::AppServer.new(journal: journal, quota: quota, section_enabled: ENV["MELOTRON_CODEX_SECTION_DESIGN_VERIFIED"] == "1",
  section_surfaces: surfaces, work_enabled: ENV["MELOTRON_CODEX_WORK_DESIGN_VERIFIED"] == "1", work_pilot: work_refs, context_enabled: ENV["MELOTRON_CODEX_LUNA_CONTEXT_VERIFIED"] == "1", context_pilot: context_refs,
  research_enabled: ENV["MELOTRON_CODEX_MUSIC_RESEARCH_VERIFIED"] == "1", research_pilot: research_ids, entity_research_enabled: entity_enabled, entity_research_quota: entity_quota,
  screen_research_enabled: ENV["MELOTRON_CODEX_SCREEN_RESEARCH_VERIFIED"] == "1", screen_research_pilot: screen_research_refs,
  local_music_relations_enabled: ENV["MELOTRON_CODEX_LOCAL_MUSIC_RELATIONS_VERIFIED"]=="1",
  local_music_relations_pilot: ENV.fetch("MELOTRON_CODEX_LOCAL_MUSIC_RELATIONS_PILOT","").split(",").map(&:strip),
  director_relations_enabled: ENV["MELOTRON_CODEX_DIRECTOR_RELATIONS_VERIFIED"] == "1",
  director_relations_pilot: ENV.fetch("MELOTRON_CODEX_DIRECTOR_RELATIONS_PILOT", "").split(",").map(&:strip),
  television_research_enabled: ENV["MELOTRON_CODEX_TV_RESEARCH_VERIFIED"] == "1",
  television_research_countries: ENV.fetch("MELOTRON_CODEX_TV_RESEARCH_COUNTRIES", "").split(",").map(&:strip),
  director_research_pilot: ENV.fetch("MELOTRON_CODEX_DIRECTOR_RESEARCH_PILOT", "").split(",").map(&:strip))
begin
  MelotronCodexSaga::BridgeServer.new(path: ENV["MELOTRON_CODEX_BRIDGE_SOCKET"], provider: provider, journal: journal).run
rescue StandardError
  warn "Melotron Codex bridge unavailable."
  exit 1
ensure
  journal&.close
end
