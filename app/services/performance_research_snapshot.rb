# Only aggregated persisted measurements. Unknown attempts are never treated
# as zero-token turns. The indexed time window bounds the read, independently
# of the process-local HTTP dashboard window.
class PerformanceResearchSnapshot
  def self.read(now: Time.current)
    known = "turn_started = 1 AND json_type(tokens, '$.totalTokens') = 'integer'"
    total, verified, no_turn, tokens = PublicWorkResearchAttempt.where(started_at: (now - 24.hours)..now).pick(
      Arel.sql("COUNT(*)"),
      Arel.sql("COUNT(CASE WHEN #{known} THEN 1 END)"),
      Arel.sql("COUNT(CASE WHEN turn_started = 0 THEN 1 END)"),
      Arel.sql("SUM(CASE WHEN #{known} THEN json_extract(tokens, '$.totalTokens') END)")
    )
    { known: verified, unknown: total - verified - no_turn, no_turn: no_turn, tokens: tokens }
  rescue ActiveRecord::ActiveRecordError
    nil
  end
end
