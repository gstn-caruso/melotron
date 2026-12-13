class CatalogMetadataImport
  KINDS = %w[films series music].freeze

  def initialize(source = MediaSource.new, movies: MovieCatalogMetadata.new, music: MusicBrainzCatalogMetadata.new)
    @source = source
    @movies = movies
    @music = music
  end

  def refresh(kind, force: false)
    raise ArgumentError, "Usá films, series o music." unless KINDS.include?(kind)
    return { updated: 0, errors: [] } unless @source.configured?

    path = Rails.root.join("storage", "catalog-metadata-#{@source.key}-#{kind}.lock")
    File.open(path, "a") do |lock|
      lock.flock(File::LOCK_EX)
      @errors = []
      @force = force
      updated = case kind
      when "films" then refresh_films
      when "series" then refresh_series
      when "music" then refresh_music
      end
      { updated: updated, errors: @errors.uniq }
    end
  end

  private

  def refresh_music
    tracks = MediaItem.in_source(@source).where(kind: "track")
    albums = MediaCollection.in_source(@source).where(kind: "album")
    entries = albums.to_a + tracks.where(media_collection_id: nil).to_a
    embedded = EmbeddedAudioMetadata.new(tracks)
    tags = entries.to_h { |entry| [entry, embedded.for(entry)] }

    updated = Set.new
    tags.each do |entry, data|
      saved = entry.imported_metadata.fetch("embedded", {}).except("checked_at")
      updated << entry if data != saved && save(entry, "embedded" => data)
    end

    pending = entries.reject do |entry|
      data = tags.fetch(entry)
      saved = entry.imported_metadata.fetch("musicbrainz", {})
      fresh?(entry, "musicbrainz") && saved["input_id"] == data["musicbrainz_id"]
    end
    pending.each_slice(12) do |batch|
      groups = fetch { @music.album_groups(batch.select { |entry| entry.kind == "album" }, tags) }
      batch.each do |entry|
        data = tags.fetch(entry)
        next if entry.kind == "album" && groups.nil? && data["musicbrainz_id"].nil?

        details = fetch { @music.details(entry, data, group: groups&.[](entry)) }
        next unless details

        result = details.merge("input_id" => data["musicbrainz_id"]).compact
        save(entry, "musicbrainz" => result)
        updated << entry if details.present?
      end
    end
    updated.size
  end

  def refresh_films
    scope = MediaItem.in_source(@source).where(kind: "movie").includes(:imdb_title_match)
    scope.find_in_batches(batch_size: 20).sum do |batch|
      updated = Set.new
      lookup = batch.reject { |film| fresh?(film, "wikidata") }
      batch.reject { |film| fresh?(film, "cinemeta") }.each do |film|
        previous_id = film.imported_metadata.dig("cinemeta", "imdb_id")
        cinemeta = fetch { @movies.cinemeta(film) }
        next unless cinemeta

        updated << film if save(film, "cinemeta" => cinemeta)
        lookup |= [film] if cinemeta["imdb_id"].present? && cinemeta["imdb_id"] != previous_id
      end
      matches = fetch { @movies.wikidata(lookup) }
      if matches
        lookup.each do |film|
          updated << film if save(film, "wikidata" => matches.fetch(film.id, {}))
        end
      end
      updated.size
    end
  end

  def refresh_series
    series = MediaCollection.in_source(@source).where(kind: "series").includes(:imdb_title_match)
    series.find_each.count do |show|
      id = ImdbItems.id_from(show.local_imdb_id) || ImdbItems.id_from(show.official_imdb_match&.imdb_id)
      next false unless id
      next false if fresh?(show, "cinemeta") && show.imported_metadata.dig("cinemeta", "input_id") == id

      details = fetch { @movies.cinemeta_series(id) }
      next false unless details

      save(show, "cinemeta" => details.merge("input_id" => id)) && details.present?
    end
  end

  def fresh?(entry, source)
    return false if @force

    data = entry.imported_metadata[source]
    return false unless data && data["checked_at"]

    valid_for = data["url"].present? ? 90.days : 7.days
    data["checked_at"] > valid_for.ago.to_i
  end

  def save(entry, results)
    return false if results.empty?

    identity = entry.catalog_identity
    entry.with_lock do
      return false unless entry.available? && entry.catalog_identity == identity

      sources = entry.imported_metadata.merge(results.transform_values do |data|
        data.merge("checked_at" => Time.current.to_i)
      end)
      entry.update_columns(catalog_metadata: { "identity" => identity, "sources" => sources })
    end
    results.values.any?(&:present?)
  end

  def fetch
    yield
  rescue CatalogMetadataClient::Unavailable => error
    @errors << error.message
    Rails.logger.warn("Metadatos del catálogo: #{error.message}")
    nil
  end
end
