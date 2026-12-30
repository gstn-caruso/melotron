require "fileutils"
require "tempfile"

# A single bounded, sequential pass over the persisted catalogue. The same
# operation can be resumed by Rake; per-provider attempts determine fairness.
class DailyCatalogEnrichment
  SCREEN_KINDS = %w[movie series episode video].freeze
  MUSIC_KINDS = %w[album track].freeze
  KINDS = (SCREEN_KINDS + MUSIC_KINDS).freeze
  DAILY_LIMITS = { "movie" => 8, "series" => 4, "episode" => 10, "video" => 4, "album" => 6, "track" => 8 }.freeze
  DAILY_REQUESTS = { "wikidata" => 35, "wikipedia" => 35, "musicbrainz" => 30 }.freeze
  MAX_ALBUM_TRACKS = 250
  MAX_ITEMS = 5_000
  MAX_REQUESTS = 10_000
  MAX_SECONDS = 6.hours.to_i

  def initialize(source = MediaSource.new, client: CatalogMetadataClient.new, budget: nil, movies: nil, wiki: nil, film_sources: nil, music: nil)
    @source, @client, @budget, @movies, @wiki, @film_sources, @music = source, client, budget, movies, wiki, film_sources, music
  end

  def call(limit: nil, requests: nil, seconds: 10.minutes.to_i)
    validate!(limit, requests, seconds)
    return {} unless @source.configured?

    @result = { inspected: 0, updated: 0, absent: 0, errors: 0, skipped_identity: 0, deferred: 0, requests: {} }
    state_file = Rails.root.join("storage", "catalog-enrichment-#{@source.key}.json")
    FileUtils.mkdir_p(state_file.dirname)
    CatalogProviderLookupLock.synchronize do
      state = read_state(state_file)
      @next_kind = state.fetch("next_kind", KINDS.first)
      limits = requests ? DAILY_REQUESTS.transform_values { requests } : DAILY_REQUESTS
      @budget ||= CatalogLookupBudget.new(client: @client, limits: limits, seconds: seconds, total_limit: requests, cooldowns: state.slice(*DAILY_REQUESTS.keys))
      @movies ||= MovieCatalogMetadata.new(@budget)
      @wiki ||= WikipediaFilmSynopses.new(@source, client: @budget)
      @film_sources ||= WikidataFilmSources.new(@source, client: @budget)
      @music ||= MusicBrainzCatalogMetadata.new(@budget)
      @remaining = limit
      begin
        run_pending(limit)
      ensure
        persist_state(state_file, @budget.cooldowns.merge("next_kind" => @next_kind))
        @result[:requests] = @budget.counts.to_h
      end
    end
    @result
  rescue CatalogProviderLookupLock::Busy
    @result.merge(busy: true)
  end

  private

  def validate!(limit, requests, seconds)
    raise ArgumentError, "Invalid item limit" if limit && (!limit.is_a?(Integer) || !(1..MAX_ITEMS).cover?(limit))
    raise ArgumentError, "Invalid request limit" if requests && (!requests.is_a?(Integer) || !(1..MAX_REQUESTS).cover?(requests))
    raise ArgumentError, "Invalid run duration" unless seconds.is_a?(Integer) && (1..MAX_SECONDS).cover?(seconds)
  end

  def screen_entries
    {
      "movie" => MediaItem.in_source(@source).where(kind: "movie").with_catalog_metadata_identities.to_a,
      "series" => MediaCollection.in_source(@source).where(kind: "series").with_catalog_metadata_identities.to_a,
      "episode" => MediaItem.in_source(@source).where(kind: "episode").with_catalog_metadata_identities.to_a,
      "video" => MediaItem.in_source(@source).where(kind: "video").with_catalog_metadata_identities.to_a
    }
  end

  def pending_screen(entries)
    entries.filter_map do |entry|
      progress = CatalogEnrichmentProgress.new(entry)
      due = screen_due(progress)
      [entry, due.map { |provider| progress.attempted_at(provider) }.min] if due.any?
    end.sort_by { |entry, oldest| [oldest, entry.id] }.map(&:first)
  end

  def screen_due(progress)
    %w[wikidata wikipedia film_sources].select { |provider| progress.due?(provider, now: Time.current) }
  end

  def run_pending(limit)
    pools = screen_entries.transform_values do |entries|
      eligible = entries.select { |entry| CatalogEnrichmentIdentity.screen(entry).present? }
      if entries.first&.kind == "episode"
        conflicts = eligible.group_by { |entry| CatalogEnrichmentIdentity.screen(entry) }.filter_map do |id, variants|
          id if variants.map { |entry| [entry.media_collection_id, entry.season, entry.episode] }.uniq.size > 1
        end.to_set
        eligible.reject! { |entry| conflicts.include?(CatalogEnrichmentIdentity.screen(entry)) }
      end
      @result[:skipped_identity] += entries.size - eligible.size
      pending_screen(eligible)
    end.merge(pending_music)
    selected = Hash.new(0)
    order = KINDS.rotate(KINDS.index(@next_kind) || 0)
    # Interleave categories within their independent quotas. The starting
    # category is persisted, so even a one-item interrupted bootstrap rotates.
    loop do
      advanced = false
      order.each do |kind|
        return if @remaining == 0
        next if !limit && selected[kind] >= DAILY_LIMITS.fetch(kind)
        group = SCREEN_KINDS.include?(kind) ? "wikidata" : "musicbrainz"
        next unless @budget.available?(group)

        while (entry = pools.fetch(kind).shift)
          processed = SCREEN_KINDS.include?(kind) ? process_screen_entry(entry) : process_music_entry(entry)
          next unless processed

          selected[kind] += 1
          @remaining -= 1 if @remaining
          @result[:inspected] += 1
          @next_kind = KINDS[(KINDS.index(kind) + 1) % KINDS.length]
          advanced = true
          break
        end
      end
      break unless advanced
    end
  end

  def process_screen_entry(entry)
    entry.reload
    progress = CatalogEnrichmentProgress.new(entry)
    due = screen_due(progress)
    return false unless entry.available? && CatalogEnrichmentIdentity.screen(entry).present? && due.any? do |provider|
      provider == "wikipedia" ? (@budget.available?("wikidata") && @budget.available?("wikipedia")) : @budget.available?("wikidata")
    end

    id = CatalogEnrichmentIdentity.screen(entry)
    if due.include?("wikidata") && @budget.available?("wikidata")
      attempt(progress, "wikidata", id: id, after: ->(stored, data) {
        if %w[movie series].include?(stored.kind)
          CatalogSagaRelationship.retain_provider_evidence(stored, data)
          CatalogSagaRelationshipDiscovery.new(@source.key).incorporate([stored.reload], schedule_editorial: false)
        end
      }) do
        result = @movies.wikidata([entry]).fetch(entry.id, {})
        data = result.except("input_id")
        result["input_id"] == id && data["imdb_id"].in?([nil, id]) ? data : {}
      end
    end
    if due.include?("wikipedia") && @budget.available?("wikidata") && @budget.available?("wikipedia")
      attempt(progress, "wikipedia", id: id) { @wiki.verified_synopses(id) }
    end
    if due.include?("film_sources") && @budget.available?("wikidata")
      rows = nil
      attempt(progress, "film_sources", id: id, after: ->(stored, _) {
        key = stored.is_a?(MediaItem) ? :media_item_id : :media_collection_id
        rows.each do |row|
          # Retain existing explicit source or previous nonempty evidence.
          item = FilmSource.find_or_initialize_by(key => stored.id, provider: row.fetch(:provider), origin: "wikidata")
          if item.new_record? || item.media_identity != row[:media_identity]
            item.assign_attributes(row.except(:provider, :origin))
          else
            item.rating = row[:rating] if item.rating.nil? && item.url == row[:url] && item.origin_url == row[:origin_url]
            item.rating_date = row[:rating_date] if item.rating.present? && item.rating_date.nil? && item.rating == row[:rating]
          end
          item.save! if item.changed?
        end
      }) do
        rows = @film_sources.verified_sources([entry]).fetch(entry.id, [])
        rows.present? ? { "links" => rows.pluck(:url) } : {}
      end
    end
    true
  end

  def pending_music
    tracks = MediaItem.in_source(@source).where(kind: "track")
    albums = MediaCollection.in_source(@source).where(kind: "album")
    [albums, tracks.includes(:file_metadata)].zip(MUSIC_KINDS).to_h do |scope, kind|
      pending = scope.to_a.map { |entry| [entry, CatalogEnrichmentProgress.new(entry)] }
        .select { |_, progress| progress.due?("musicbrainz", now: Time.current) }
        .sort_by { |entry, progress| [progress.attempted_at("musicbrainz"), entry.id] }.map(&:first)
      [kind, pending]
    end
  end

  def process_music_entry(entry)
    entry.reload
    progress = CatalogEnrichmentProgress.new(entry)
    return false unless entry.available? && progress.due?("musicbrainz", now: Time.current) && @budget.available?("musicbrainz")

    members = entry.kind == "album" ? entry.available_items.where(kind: "track") : MediaItem.where(id: entry.id)
    embedded = EmbeddedAudioMetadata.new(members)
    tags = embedded.for(entry)
    rows = nil
    expectations = members.includes(:file_metadata).to_h { |track| [track.id, CatalogEnrichmentIdentity.for(track)] } if entry.kind == "album"
    attempt(progress, "musicbrainz", id: tags["musicbrainz_id"], after: ->(stored, _) { enrich_album_tracks(stored, rows, embedded, expectations) if rows.present? }) do
      if entry.kind == "album"
        groups = @music.album_groups([entry], { entry => tags })
        details, rows = @music.album_with_tracks(entry, tags, group: groups[entry])
        details
      else
        @music.details(entry, tags, group: nil)
      end
    end
    true
  end

  def enrich_album_tracks(album, rows, embedded, expectations)
    tracks = album.available_items.where(kind: "track").includes(:file_metadata).to_a
    return unless tracks.size.between?(1, MAX_ALBUM_TRACKS) && tracks.size == rows.size && expectations == tracks.to_h { |track| [track.id, CatalogEnrichmentIdentity.for(track)] }

    positions = rows.group_by { |row| [row[:disc], row[:track]] }
    # Only transfer recording-level evidence when the complete numbered release
    # agrees with the local album, including embedded recording IDs if present.
    pairs = tracks.map do |track|
      candidates = positions[[track.disc || 1, track.track]]
      row = candidates&.one? && candidates.first
      return unless row && MediaText.normalize(track.title) == MediaText.normalize(row[:title])
      id = embedded.for(track)["musicbrainz_id"]
      return if id && id != row[:id]
      [track, row]
    end
    return unless pairs.map { |_, row| [row[:disc], row[:track]] }.uniq.size == tracks.size

    pairs.each do |track, row|
      progress = CatalogEnrichmentProgress.new(track)
      next unless progress.due?("musicbrainz", now: Time.current)

      @result[:updated] += 1 if progress.record("musicbrainz", row.fetch(:data), outcome: "found", input_id: row.fetch(:id))
    end
  end

  def attempt(progress, provider, id:, after: nil)
    result = yield || {}
    outcome = result.present? ? "found" : "absent"
    saved = progress.record(provider, result, outcome: outcome, input_id: id) do |entry|
      after&.call(entry, result)
    end
    @result[outcome == "found" ? :updated : :absent] += 1 if saved
  rescue CatalogLookupBudget::Deferred
    @result[:deferred] += 1
  rescue CatalogMetadataClient::Unavailable, WikipediaFilmSynopses::Unavailable, WikidataFilmSources::Unavailable, KeyError, TypeError => error
    @result[:errors] += 1
    progress.record(provider, {}, outcome: "error", input_id: id)
    Rails.logger.warn("Catalog enrichment #{provider}: #{error.class}")
  end

  def read_state(path)
    data = JSON.parse(File.read(path)) if path.file? && path.size < 4096
    return {} unless data.is_a?(Hash)

    state = data.slice(*DAILY_REQUESTS.keys).select { |_, value| value.is_a?(Integer) }
    state["next_kind"] = data["next_kind"] if KINDS.include?(data["next_kind"])
    state
  rescue JSON::ParserError, Errno::ENOENT
    {}
  end

  def persist_state(path, data)
    Tempfile.create("catalog-enrichment", path.dirname) do |file|
      file.write(data.to_json)
      file.flush
      File.rename(file.path, path)
    end
  end
end
