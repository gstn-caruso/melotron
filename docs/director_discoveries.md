# Director discoveries

The person page keeps its normal local directing credits. A separate selection of locally available films or series by other directors requires an exact current public work identifier, identified directing credits from the same identity provider, and at least one shared topic (genre alone is not evidence). The bounded, tool-free Sol low selector chooses IDs and one or two observed facts; it cannot generate free-form claims. A co-directed work, an ambiguous public identity, or an unidentified director is excluded. The presentation rechecks current identities, actual credits and profile visibility.

The public dossier extends the existing research ledger, not the local catalogue. Its fixed, bounded Wikidata queries distinguish own filmography (P57) and other directors' works that share an explicit subject (P921); the candidate's complete returned P57 set is aggregated before applying the result bound. The medium selector uses only supplied public evidence. A maximum of 60 verified public filmography entries is retained per dossier; the interface marks a truncated selection, not a complete filmography promise. At render time a locally owned canonical IMDb identity is never also shown as external. A local unverified IMDb hint can conservatively suppress an external duplicate but not grant a local link; hidden/unavailable entries stay hidden.

No additional recurring job or worker is introduced. Both modes use the existing entity research heartbeat/single provider lock. Local pilots re-evaluate persisted facts at most every 15 minutes and admit at most one attempt per director per rolling day; unchanged metadata costs no model turn. Public dossiers follow the existing signature/TTL/attempt ledger. A failed director dossier never retries automatically. Authenticated no-turn rejections and deterministic invalid selections are terminal for that director but do not stop unrelated research; uncertain transport/turn failures and outstanding running claims block the scheduler until inspected. Legacy research failure policy is unchanged.

## Disabled by default

No new feature is activated by deployment alone. An operator must explicitly verify the account, quota, host checkout, bridge socket, and pilot before setting these options.

- Local Rails adapter: `MELOTRON_DIRECTOR_RELATIONS_ENABLED=1`, `MELOTRON_DIRECTOR_RELATIONS_SOCKET`, and `MELOTRON_DIRECTOR_RELATIONS_PILOT` (up to three exact provider/person refs).
- Local host bridge: `MELOTRON_CODEX_DIRECTOR_RELATIONS_VERIFIED=1` and `MELOTRON_CODEX_DIRECTOR_RELATIONS_PILOT` with the same references.
- Public research: both the normal entity research gates and explicit `MELOTRON_DIRECTOR_RESEARCH_PILOT` (Rails) / `MELOTRON_CODEX_DIRECTOR_RESEARCH_PILOT` (bridge), up to three `director:Q…` references. Director research remains on the strict quota policy; no null-secondary exception.
- Both modes are evaluated only when the existing research scheduler is enabled.

Only verified public IDs and bounded title/topic metadata enter these contracts. No paths, profile history, private account, or local filenames enter the host request. Public links are generated from validated IMDb and Wikidata identifiers.

Tests use fake sources and fake model channels; no provider requests or model turns are needed.
