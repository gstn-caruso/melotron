# Attempt information belongs to the same persisted catalogue identity as the
# data; never replace a nonempty provider value with an absent result.
class CatalogEnrichmentProgress
  def initialize(entry)
    @entry = entry
    @identity = CatalogEnrichmentIdentity.for(entry)
  end

  def attempted_at(provider)
    attempt = @entry.catalog_metadata_snapshot.enrichment_attempt(provider)
    return 0 unless attempt["identity"] == @identity

    attempt["at"].to_i
  end

  def due?(provider, now:)
    attempt = @entry.catalog_metadata_snapshot.enrichment_attempt(provider)
    return attempt["identity"] != @identity if provider == "embedded"
    if provider == "public_identity" && @entry.kind == "episode"
      return true if attempt["outcome"] == "found" && CatalogPublicIdentity.current(@entry).nil?
      return true if attempt["reason"] == "missing_parent_identity" && CatalogPublicIdentity.parent_reference(@entry).present?
    end
    unless attempt["identity"] == @identity
      snapshot = @entry.catalog_metadata_snapshot
      id = CatalogEnrichmentIdentity.screen(@entry)
      return false if snapshot.fresh?(provider, at: now) && @entry.catalog_provider_identity_matches?(provider) &&
        (id.nil? || snapshot.input_id(provider) == id)
      return true
    end

    interval = { "found" => 90.days, "absent" => 7.days, "error" => 1.day }.fetch(attempt["outcome"], 1.day)
    attempted_at(provider) <= (now - interval).to_i
  end

  # All evidence is validated against the identity captured before the query.
  # No provider failure or empty result erases existing metadata.
  def record(provider, result, outcome:, input_id: nil, at: Time.current, reason: nil)
    recorded = @entry.with_current_catalog_lock do
      @entry.association(:imdb_title_match).reset
      @entry.association(:imdb_match_decisions).reset
      if @entry.is_a?(MediaItem)
        @entry.association(:media_collection).reset
        @entry.association(:file_metadata).reset
      end
      return false unless @entry.available? && CatalogEnrichmentIdentity.for(@entry) == @identity
      if provider == "public_identity" && result.present? && @entry.kind == "episode"
        return false unless result["parent"] == CatalogPublicIdentity.parent_reference(@entry)
      end
      if %w[wikidata wikipedia film_sources].include?(provider) && input_id.present?
        return false unless input_id == CatalogPublicIdentity.reference(@entry)
      end

      music_fingerprint=LocalMusicRelationRequests.fingerprint(@entry)
      snapshot = @entry.catalog_metadata_snapshot
      document = snapshot.recording_enrichment(provider, @identity, outcome, at: at, reason: reason)
      if provider == "embedded"
        # Embedded evidence belongs to the current file revision, not a
        # remote response. Replacing it also removes tags deleted locally.
        document = CatalogMetadataSnapshot.new(@entry.catalog_identity, document).recording(provider, result, at: at)
      elsif result.present?
        old = provider == "public_identity" ? {} : snapshot.content(provider).except("input_id")
        # If the provider identity changed, do not carry stale evidence forward.
        old = {} if input_id && snapshot.input_id(provider).present? && snapshot.input_id(provider) != input_id
        old = {} unless @entry.catalog_provider_identity_matches?(provider)
        changed_url = old["url"].present? && result["url"].present? && old["url"] != result["url"]
        changed_group = provider == "musicbrainz" && @entry.kind == "album" &&
          old["release_group_id"].present? && result["release_group_id"].present? && old["release_group_id"] != result["release_group_id"]
        if changed_url || changed_group
          # A verified release-group transition is a replacement, not a merge:
          # retaining credits from an arbitrary edition misattributes them.
          if provider == "musicbrainz" && replace_album_evidence?(snapshot, old, result)
            old = {}
          else
            document = snapshot.recording_enrichment(provider, @identity, "error", at: at)
            @entry.update_columns(catalog_metadata: document)
            return false
          end
        end
        data = fill_missing(old, result)
        if provider == "wikidata" && outcome == "found" && input_id.present? && snapshot.input_id(provider).in?([nil, input_id]) &&
          old["url"] == result["url"] && result["url"].to_s.match?(%r{\Ahttps://www\.wikidata\.org/wiki/Q[1-9]\d*\z})
          refresh_director_claims(data, old, result)
        end
        document = CatalogMetadataSnapshot.new(@entry.catalog_identity, document).recording(provider, data, input_id: input_id, at: at)
      end
      @entry.update_columns(catalog_metadata: document)
      LocalMusicRelationRequests.notify_entry(@entry,previous:music_fingerprint)
      yield @entry if block_given? && result.present?
      PrepareBriefSynopsisJob.notify(@entry) if result.present? && %w[wikipedia public_identity].include?(provider)
      true
    end
    recorded == true
  end

  private

  def replace_album_evidence?(snapshot, old, result)
    return false unless @entry.kind == "album"

    old_url = album_musicbrainz_url(old["url"])
    new_url = album_musicbrainz_url(result["url"])
    group_id = result["release_group_id"]
    return false unless old_url && new_url && EmbeddedAudioMetadata::MUSICBRAINZ_ID.match?(group_id.to_s)
    return false if new_url[1] == "release-group" && new_url[2] != group_id

    # An explicit current file identity is authoritative, including when
    # it contradicts an old otherwise plausible group match.
    embedded = snapshot.content("embedded") if snapshot.enrichment_attempt("embedded")["identity"] == @identity
    explicit_group = embedded&.fetch("release_group_id", nil)
    explicit_release = embedded&.fetch("musicbrainz_id", nil)
    return false if explicit_group.present? && explicit_group != group_id
    return false if explicit_release.present? && !(new_url[1] == "release" && explicit_release == new_url[2])

    old_group = old["release_group_id"] || (old_url[2] if old_url[1] == "release-group")
    return false if old_url[1] == "release-group" && old_group != old_url[2]
    old_group == group_id || explicit_group == group_id || explicit_release.present?
  end

  def album_musicbrainz_url(url)
    %r{\Ahttps://musicbrainz\.org/(release|release-group)/([0-9a-f-]+)\z}i.match(url.to_s)&.then do |match|
      match if EmbeddedAudioMetadata::MUSICBRAINZ_ID.match?(match[2])
    end
  end

  # The verified work's new P21 claims supersede previous claims for
  # exactly the same director identity. Leave other credit fields intact.
  def refresh_director_claims(data, old, result)
    previous = old.dig("credits", "director")
    incoming = result.dig("credits", "director")
    return unless previous.is_a?(Array) && previous.any? && incoming.is_a?(Array)

    claims = incoming.group_by { |credit| ScreenPersonIdentity.from_credit(credit) }
    data["credits"] = data.fetch("credits").merge("director" => previous.map do |credit|
      identity = ScreenPersonIdentity.from_credit(credit)
      next credit unless identity&.provider == "wikidata"

      refreshed = credit.except("gender_claims")
      evidence = claims.fetch(identity, []).flat_map { |person| Array(person["gender_claims"]) }.uniq
      refreshed["gender_claims"] = evidence if evidence.any?
      refreshed
    end)
  end

  def fill_missing(old, incoming)
    old.merge(incoming) do |_key, previous, next_value|
      if previous.is_a?(Hash) && next_value.is_a?(Hash)
        fill_missing(previous, next_value)
      else
        previous.present? ? previous : next_value
      end
    end
  end
end
