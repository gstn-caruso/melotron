require "digest"

# Draft v2: extend one editorial Luna decision, never change v1 membership
# signatures or make a second request for a series in the same saga inventory.
class CatalogSagaContextInput
  SUMMARY_LIMIT = 900
  MAX_SERIES = 2
  SERIES_REFERENCE = /\Acollection:[1-9]\d{0,17}\z/

  def initialize(saga, series_refs:)
    @base = CatalogSagaEditorialInput.new(saga)
    @series_refs = valid_refs(series_refs)
    @series = @base.works.filter_map do |member|
      next unless member.role == "series" && @series_refs.include?(member.reference)
      synopsis = SeriesSynopsis.new(member.entry)
      synopsis if synopsis.supported?
    end
  end

  def supported? = @base.supported?

  # Keep membership recognizable even if the contextual pilot is disabled.
  # Legacy signatures remain exactly the original 64-character hash.
  def signature
    digest = Digest::SHA256.hexdigest([@base.signature, inventory.except(:cover_candidates),
      @series.map(&:signature), "saga-context-v2"].to_json)
    "context-v2:#{@base.signature}:#{digest}"
  end

  def self.same_membership?(context_signature, membership_signature)
    context_signature.to_s.match?(/\Acontext-v2:#{Regexp.escape(membership_signature)}:[0-9a-f]{64}\z/)
  end

  def inventory
    facts = @base.inventory
    members = @base.works.index_by(&:reference)
    works = facts.fetch(:works).map do |work|
      entry = members.fetch(work.fetch(:ref)).entry
      description = entry.manual_metadata.key?("synopsis") ? entry.display_synopsis : entry.original_synopsis
      text = description&.fetch("text", nil).to_s.scrub.gsub(/[\p{Cc}]/, " ").squish.first(600).presence
      work.except(:synopsis).merge(synopsis: text).compact
    end
    facts.merge(works: works, series_overview_inputs: @series.map(&:inventory))
  end

  def normalize(response)
    return unless response.is_a?(Hash) && response.keys.sort == %w[cover series_overviews summary works]
    normalized = @base.normalize(response.except("series_overviews"), summary_limit: SUMMARY_LIMIT, paragraphs: true)
    return unless normalized

    choices = @series.index_by(&:reference)
    rows = response["series_overviews"]
    return unless rows.is_a?(Array) && rows.size == choices.size &&
      rows.all? { |row| row.is_a?(Hash) && row.keys.sort == %w[ref summary] &&
        choices.key?(row["ref"]) && SeriesSynopsis.normalize(row["summary"]) } &&
      rows.map { |row| row["ref"] }.uniq.size == choices.size

    normalized.merge(series_overviews: rows.to_h { |row| [row["ref"], {
      summary: SeriesSynopsis.normalize(row["summary"]), signature: choices.fetch(row["ref"]).signature
    }] })
  end

  # Validate every series again under lock before any update. Returning nil
  # aborts the whole saga/series publication without a partial result.
  def series_publications(overviews)
    return unless overviews.is_a?(Hash) && overviews.keys.sort == @series.map(&:reference).sort

    @series.sort_by(&:reference).map do |synopsis|
      entry = synopsis.series
      return unless entry.lock_current_catalog_entry
      row = overviews.fetch(synopsis.reference)
      attributes = synopsis.publication_attributes(row.fetch(:summary), expected_signature: row.fetch(:signature))
      return unless attributes
      [entry, attributes]
    end
  end

  private

  def valid_refs(values)
    return [] unless values.is_a?(Array) && values.size <= MAX_SERIES && values.uniq.size == values.size &&
      values.all? { |value| value.is_a?(String) && SERIES_REFERENCE.match?(value) }

    values
  end
end
