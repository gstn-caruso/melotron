module CatalogMetadata
  extend ActiveSupport::Concern

  CREDIT_GROUPS = %w[director cast artist performer conductor composer arranger producer].freeze

  included do
    scope :with_catalog_metadata_identities, -> { preload(*model.catalog_metadata_identity_associations) }
  end

  class_methods do
    # The scan columns already describe an entry that has no classification
    # data from any other source. Only rows with such data need a metadata-aware
    # projection; the actual precedence and identity checks stay on the entry.
    def catalog_classification_metadata_expression
      Arel.sql(<<~SQL.squish)
        json_type(manual_metadata, '$.genres') IS NOT NULL OR json_type(manual_metadata, '$.countries') IS NOT NULL OR
        json_type(nfo_metadata, '$.genres') IS NOT NULL OR json_type(nfo_metadata, '$.countries') IS NOT NULL OR
        EXISTS (SELECT 1 FROM json_each(catalog_metadata, '$.sources') AS provider
          WHERE CASE WHEN provider.type = 'object' THEN
            json_type(provider.value, '$.genres') IS NOT NULL OR json_type(provider.value, '$.countries') IS NOT NULL
          END)
      SQL
    end

    def catalog_metadata_identity_associations
      identity = [:imdb_title_match, :imdb_match_decisions]
      return identity unless reflect_on_association(:media_collection)

      [*identity, { media_collection: identity }]
    end
  end

  def catalog_identity
    [kind, title, original_title, artist, year, imdb_id]
  end

  def catalog_metadata_snapshot
    CatalogMetadataSnapshot.new(catalog_identity, catalog_metadata)
  end

  def imported_metadata
    sources = catalog_metadata_snapshot.sources
    imdb = sources["imdb"]
    sources = sources.except("imdb") if imdb && imdb["match_identity"] != imdb_match_identity
    sources.select { |provider, data| catalog_provider_identity_matches?(provider, data) }
  end

  def catalog_provider_identity_matches?(provider, data = catalog_metadata_snapshot.source(provider))
    return CatalogPublicIdentity.current(self).present? if provider == "public_identity"
    return true unless %w[cinemeta wikidata wikipedia].include?(provider)

    if catalog_metadata_snapshot.enrichment_attempt(provider).present? && (data["input_id"].present? || kind == "episode")
      ref = CatalogPublicIdentity.reference(self)
      return false unless ref.present? && ref == data["input_id"]
    end
    if CatalogPublicIdentity.public_only?(self)
      proof = CatalogPublicIdentity.current(self)
      known = proof.values_at("qid", "imdb_id").compact
      claimed = data.values_at("input_id", "imdb_id").compact.select { |id| ImdbItems::ID.match?(id.to_s) || CatalogPublicIdentity::QID.match?(id.to_s) }
      return false unless (claimed - known).empty?
    end
    accepts_catalog_provider_identity?(provider_id: data["imdb_id"], input_id: data["input_id"])
  end

  def record_catalog_metadata(provider, data, input_id: nil)
    identity = catalog_identity
    stored = with_current_catalog_lock do
      next false unless available? && catalog_identity == identity

      music_fingerprint=LocalMusicRelationRequests.fingerprint(self)
      document = catalog_metadata_snapshot.recording(provider, data, input_id: input_id, at: Time.current)
      saved = update_columns(catalog_metadata: document)
      LocalMusicRelationRequests.notify_entry(self, previous: music_fingerprint) if saved
      saved
    end
    !!stored && (data.present? || input_id.present?)
  end

  def catalog_wikipedia_synopsis
    translations = imported_metadata.dig("wikipedia", "translations") || {}
    [I18n.locale.to_s, "en"].uniq.each do |language|
      synopsis = translations[language]
      return synopsis if synopsis.is_a?(Hash) && synopsis["text"].present?
    end
    nil
  end

  def catalog_genres
    manual_metadata.fetch("genres") { original_catalog_genres }
  end

  def original_catalog_genres
    genres_from(metadata_entries(imported_metadata))
  end

  def catalog_countries
    manual_metadata.fetch("countries") { original_catalog_countries }
  end

  def original_catalog_countries
    countries_from(metadata_entries(imported_metadata))
  end

  def catalog_topics
    topics_from(metadata_entries(imported_metadata)).merge(genres: catalog_genres)
  end

  def catalog_directors(sources: imported_metadata)
    manual_metadata.fetch("credits", {}).fetch("director") do
      metadata_entries(sources).flat_map { |entry| Array(entry.dig("credits", "director")) }
    end
  end

  def catalog_details
    details = original_catalog_details
    details.merge(genres: manual_metadata.fetch("genres", details[:genres]),
      countries: manual_metadata.fetch("countries", details[:countries]),
      credits: details[:credits].merge(manual_metadata.fetch("credits", {})))
  end

  def original_catalog_details
    sources = imported_metadata
    data = metadata_entries(sources)
    screen_people = %w[movie series].include?(kind)
    credits = CREDIT_GROUPS.to_h do |group|
      people = data.flat_map { |entry| entry.dig("credits", group) || [] }
      people = people.group_by do |person|
        identity = ScreenPersonIdentity.from_credit(person) if screen_people && ScreenPersonIdentity::ROLES.include?(group)
        identity || MediaText.normalize(person.fetch("name"))
      end.values.map do |variants|
        roles = variants.filter_map { |person| person["role"].presence }.uniq
        variants.first.merge("role" => roles.join(", ").presence).compact
      end
      [group, people]
    end
    credits["artist"] = [{ "name" => artist }] if credits["artist"].empty? && artist.present?

    links = sources.filter_map do |provider, entry|
      next if provider == "imdb" && entry["genres"].blank?
      [provider, entry["url"]] if entry["url"].present?
    end.to_h
    if (identity = CatalogPublicIdentity.current(self))
      provider = identity["provider"] == "wikidata" ? "wikidata" : "cinemeta_public"
      links[provider] ||= identity["entity_url"]
    end
    labels = kind == "album" ? Array(sources.dig("musicbrainz", "record_labels")).grep(String) : []
    {
      **topics_from(data), countries: countries_from(data), credits: credits, screen_people: screen_people, sources: links,
      record_labels: labels
    }

  end

  private

  def metadata_entries(sources)
    [nfo_metadata, sources["cinemeta"], *sources.except("cinemeta").values].compact
  end

  def countries_from(data)
    data.flat_map { |entry| Array(entry["countries"]) }
      .filter_map { |name| name.squish.presence if name.is_a?(String) }.uniq { |name| MediaText.normalize(name) }
  end

  def topics_from(data)
    {
      tags: data.flat_map { |entry| entry.fetch("tags", []) }.uniq { |name| MediaText.normalize(name) },
      genres: genres_from(data)
    }
  end

  def genres_from(data)
    (Array(try(:genres)) + data.flat_map { |entry| entry.fetch("genres", []) })
      .uniq { |name| MediaText.normalize(name) }
  end
end
