require "fileutils"
require "tempfile"

# A single bounded, sequential pass over the persisted catalogue. The same
# operation can be resumed by Rake; per-provider attempts determine fairness.
class DailyCatalogEnrichment
  SCREEN_KINDS = %w[movie series episode video].freeze
  MUSIC_KINDS = %w[album track].freeze
  KINDS = (SCREEN_KINDS + MUSIC_KINDS).freeze
  PRIORITY = %w[movie video movie series movie episode video series episode album track].freeze
  DAILY_LIMITS = { "movie" => 8, "series" => 4, "episode" => 10, "video" => 4, "album" => 6, "track" => 8 }.freeze
  DAILY_REQUESTS = { "wikidata" => 35, "wikipedia" => 35, "musicbrainz" => 30, "cinemeta" => 25 }.freeze
  MAX_ALBUM_TRACKS = 250
  MAX_ITEMS = 5_000
  MAX_REQUESTS = 10_000
  MAX_SECONDS = 6.hours.to_i

  def initialize(source = MediaSource.new, client: CatalogMetadataClient.new, budget: nil, movies: nil, wiki: nil, film_sources: nil, music: nil, identity_discovery: nil)
    @source, @client, @budget, @movies, @wiki, @film_sources, @music = source, client, budget, movies, wiki, film_sources, music
    @identity_discovery = identity_discovery
  end

  def call(limit: nil, requests: nil, seconds: 10.minutes.to_i, discover_identities: false, album_id: nil, music_only: false, person_profiles: false, person_portrait_retry: nil, person_portrait_retry_version: nil)
    validate!(limit, requests, seconds)
    raise ArgumentError, "Invalid music-only scope" unless [true, false].include?(music_only)
    raise ArgumentError, "Invalid targeted album" if album_id && (!album_id.is_a?(Integer) || !album_id.positive? || limit || music_only)
    raise ArgumentError, "MusicBrainz request budget exceeds daily limit" if music_only && requests && requests > DAILY_REQUESTS.fetch("musicbrainz")
    if !person_portrait_retry_version.nil? && (!person_portrait_retry || !CatalogPersonProfile::PORTRAIT_RETRY_VERSIONS.include?(person_portrait_retry_version))
      raise ArgumentError, "Invalid isolated portrait retry version"
    end
    if person_portrait_retry
      raise ArgumentError, "Invalid isolated portrait retry" unless CatalogPersonProfilesImport.valid_retry_qids?(person_portrait_retry) &&
        !album_id && !music_only && !limit && !person_profiles && !discover_identities && requests && (1..18).cover?(requests) && seconds <= 300
    end
    return {} unless @source.configured?

    @result = { inspected: 0, updated: 0, absent: 0, errors: 0, skipped_identity: 0, deferred: 0, requests: {}, identity_reasons: {}, identities_found: 0, identities_by_kind: {} }
    @discover_identities = discover_identities
    state_file = Rails.root.join("storage", "catalog-enrichment-#{@source.key}.json")
    FileUtils.mkdir_p(state_file.dirname)
    CatalogProviderLookupLock.synchronize do
      state = read_state(state_file)
      person_schedule = CatalogPersonProfileSchedule.new(state["person_profiles"]) do |attempt|
        # Commit the selected QID before external I/O, under the same lock. A
        # killed worker must not indefinitely select the same failed lookup.
        persisted = state.slice("next_kind", "next_slot", "identity_mode").merge(@budget.cooldowns)
        persist_state(state_file, persisted.merge("person_profiles" => attempt))
      end
      @next_slot = state.fetch("next_slot", PRIORITY.index(state["next_kind"]) || 0)
      @next_slot = 0 if @discover_identities && !state["identity_mode"]
      limits = requests ? DAILY_REQUESTS.transform_values { requests } : DAILY_REQUESTS
      limits = limits.slice("musicbrainz") if music_only
      limits = limits.slice("wikidata") if person_portrait_retry
      @budget ||= CatalogLookupBudget.new(client: @client, limits: limits, seconds: seconds, total_limit: requests, cooldowns: state.slice(*DAILY_REQUESTS.keys))
      @movies ||= MovieCatalogMetadata.new(@budget)
      @wiki ||= WikipediaFilmSynopses.new(@source, client: @budget)
      @film_sources ||= WikidataFilmSources.new(@source, client: @budget)
      @music ||= MusicBrainzCatalogMetadata.new(@budget)
      @identity_discovery ||= CatalogIdentityDiscovery.new(@budget) if @discover_identities
      @remaining = limit
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds if music_only
      begin
        if person_portrait_retry
          @result[:portrait_retry] = CatalogPersonProfilesImport.new(@source, client: @budget).retry_portraits(person_portrait_retry, version: person_portrait_retry_version || CatalogPersonProfile::PORTRAIT_RETRY_VERSION)
        elsif person_profiles && !album_id && !music_only && @budget.available?("wikidata")
          @result[:person_profiles] = CatalogPersonProfilesImport.new(@source, client: @budget, schedule: person_schedule).call
        end
        (album_id ? run_album(album_id) : run_pending(limit, music_only: music_only, deadline: deadline)) unless person_portrait_retry
      ensure
        cursor = (album_id || music_only || person_portrait_retry) ? state.slice("next_kind", "next_slot", "identity_mode") : {"next_slot" => @next_slot, "identity_mode" => @discover_identities}
        profile_cursor = person_schedule.checkpoint
        cursor["person_profiles"] = profile_cursor if profile_cursor["after"].any?
        persist_state(state_file, @budget.cooldowns.merge(cursor))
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
      "series" => Series.in_source(@source).with_catalog_metadata_identities.to_a,
      "episode" => MediaItem.in_source(@source).where(kind: "episode").with_catalog_metadata_identities.to_a,
      "video" => MediaItem.in_source(@source).where(kind: "video").with_catalog_metadata_identities.to_a
    }
  end

  def pending_screen(entries)
    entries.filter_map do |entry|
      progress = CatalogEnrichmentProgress.new(entry)
      due = screen_due(entry, progress)
      [entry, due.map { |provider| progress.attempted_at(provider) }.min] if due.any?
    end.sort_by { |entry, oldest| [oldest, entry.id] }.map(&:first)
  end

  def screen_due(entry, progress)
    providers = if CatalogPublicIdentity.reference(entry)
      %w[wikidata wikipedia film_sources]
    elsif @discover_identities
      ["public_identity"]
    else
      []
    end
    providers.select { |provider| progress.due?(provider, now: Time.current) }
  end

  def run_album(id)
    album = CatalogGroup.in_source(@source).find_by(id: id, kind: "album")
    @result[:inspected] += 1 if album && process_music_entry(album)
  end

  def pending_screens
    screen_entries.transform_values do |entries|
      eligible = entries.select { |entry| CatalogPublicIdentity.reference(entry).present? || @discover_identities }
      if entries.first&.kind == "episode"
        conflicts = eligible.select { |entry| CatalogPublicIdentity.reference(entry) }.group_by { |entry| CatalogPublicIdentity.reference(entry) }.filter_map do |id, variants|
          id if variants.map { |entry| [entry.media_collection_id, entry.season, entry.episode] }.uniq.size > 1
        end.to_set
        eligible.reject! { |entry| conflicts.include?(CatalogPublicIdentity.reference(entry)) }
      end
      @result[:skipped_identity] += entries.size - eligible.size
      pending_screen(eligible)
    end
  end

  def run_pending(limit, music_only:, deadline:)
    pools = music_only ? pending_music : pending_screens.merge(pending_music)
    priority = music_only ? MUSIC_KINDS : PRIORITY
    selected = Hash.new(0)
    order = (0...priority.size).to_a.rotate(music_only ? 0 : @next_slot)
    # Interleave categories within their independent quotas. The starting
    # category is persisted, so even a one-item interrupted bootstrap rotates.
    loop do
      advanced = false
      order.each do |slot|
        kind = priority[slot]
        return if @remaining == 0 || (deadline && Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline)
        next if !limit && selected[kind] >= DAILY_LIMITS.fetch(kind)
        group = SCREEN_KINDS.include?(kind) ? "wikidata" : "musicbrainz"
        next unless MUSIC_KINDS.include?(kind) || @budget.available?(group) || (@discover_identities && SCREEN_KINDS.include?(kind) && @budget.available?("cinemeta"))

        while (entry = pools.fetch(kind).shift)
          return if deadline && Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
          # Once the remote budget is exhausted, there is no work for a
          # music entry whose local evidence was already current.
          next if MUSIC_KINDS.include?(kind) && !@budget.available?(group) && !@embedded_pending.include?([kind, entry.id])

          processed = SCREEN_KINDS.include?(kind) ? process_screen_entry(entry) : process_music_entry(entry)
          next unless processed

          selected[kind] += 1
          @remaining -= 1 if @remaining
          @result[:inspected] += 1
          @next_slot = (slot + 1) % PRIORITY.size unless music_only
          advanced = true
          break
        end
      end
      break unless advanced
    end
  end

  def process_screen_entry(entry)
    return false unless entry.reload_current_catalog_entry
    progress = CatalogEnrichmentProgress.new(entry)
    due = screen_due(entry, progress)
    return false unless entry.available?
    return discover_identity(entry, progress) if due.include?("public_identity")
    return false unless CatalogPublicIdentity.reference(entry).present? && due.any? do |provider|
      provider == "wikipedia" ? (@budget.available?("wikidata") && @budget.available?("wikipedia")) : @budget.available?("wikidata")
    end

    id = CatalogPublicIdentity.reference(entry)
    if due.include?("wikidata") && @budget.available?("wikidata")
      attempt(progress, "wikidata", id: id, after: ->(stored, data) {
        if %w[movie series].include?(stored.kind)
          CatalogSagaRelationship.retain_provider_evidence(stored, data)
          fresh = stored.reload_current_catalog_entry
          CatalogSagaRelationshipDiscovery.new(@source.key).incorporate([fresh], schedule_editorial: false) if fresh
        end
      }) do
        result = if CatalogEnrichmentIdentity.screen(entry)
          @movies.wikidata([entry]).fetch(entry.id, {})
        else
          @movies.wikidata([entry], references: { entry.id => id }).fetch(entry.id, {})
        end
        data = result.except("input_id")
        result["input_id"] == id && data["imdb_id"].in?([nil, CatalogPublicIdentity.imdb_reference(entry)]) ? data : {}
      end
    end
    return true unless entry.reload_current_catalog_entry
    if due.include?("wikipedia") && @budget.available?("wikidata") && @budget.available?("wikipedia")
      attempt(progress, "wikipedia", id: id) { @wiki.verified_synopses(id) }
    end
    return true unless entry.reload_current_catalog_entry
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

  def discover_identity(entry, progress)
    return false unless @budget.available?("wikidata") || @budget.available?("cinemeta")
    fingerprint = CatalogPublicIdentity.fingerprint(entry)
    result = @identity_discovery.discover(entry)
    data = result.data
    if data.present?
      saved = progress.record("public_identity", data.merge("kind" => entry.kind, "fingerprint" => fingerprint), outcome: "found", input_id: data["qid"] || data["imdb_id"] || data["episode_ref"])
      if saved
        @result[:identities_found] += 1
        count_identity(entry.kind, "found")
      end
    else
      progress.record("public_identity", {}, outcome: "absent", reason: result.reason)
      count_identity(entry.kind, result.reason)
    end
    true
  rescue CatalogLookupBudget::Deferred
    @result[:deferred] += 1
    true
  rescue CatalogMetadataClient::Unavailable, KeyError, TypeError => error
    progress.record("public_identity", {}, outcome: "error", reason: "provider_error")
    @result[:errors] += 1
    Rails.logger.warn("Catalog identity discovery: #{error.class}")
    true
  end

  def count_identity(kind, reason)
    counts = (@result[:identities_by_kind][kind] ||= {})
    counts[reason] = counts.fetch(reason, 0) + 1
    @result[:identity_reasons][reason] = @result[:identity_reasons].fetch(reason, 0) + 1 unless reason == "found"
  end

  def pending_music
    tracks = MediaItem.in_source(@source).where(kind: "track")
    albums = Album.in_source(@source)
    @embedded_pending = Set.new
    [albums, tracks.includes(:file_metadata)].zip(MUSIC_KINDS).to_h do |scope, kind|
      pending = scope.to_a.map { |entry| [entry, CatalogEnrichmentProgress.new(entry)] }
        .select do |entry, progress|
          local_due = progress.due?("embedded", now: Time.current)
          @embedded_pending << [kind, entry.id] if local_due
          local_due || (@budget.available?("musicbrainz") && progress.due?("musicbrainz", now: Time.current))
        end
        .sort_by { |entry, progress| [[progress.attempted_at("embedded"), progress.attempted_at("musicbrainz")].min, entry.id] }.map(&:first)
      [kind, pending]
    end
  end

  def process_music_entry(entry)
    return false unless entry.reload_current_catalog_entry
    progress = CatalogEnrichmentProgress.new(entry)
    return false unless entry.available?
    embedded_due = progress.due?("embedded", now: Time.current)
    music_due = progress.due?("musicbrainz", now: Time.current) && @budget.available?("musicbrainz")
    return false unless embedded_due || music_due

    members = entry.is_a?(Album) ? entry.tracks : MediaItem.where(id: entry.id)
    embedded = EmbeddedAudioMetadata.new(members)
    tags = embedded.for(entry)
    checked = false
    if embedded_due
      previous = entry.catalog_metadata_snapshot.content("embedded")
      checked = progress.record("embedded", tags, outcome: tags.present? ? "found" : "absent")
      @result[:updated] += 1 if checked && previous != tags
      return false unless checked
    end
    return checked unless music_due
    if @discover_identities && entry.year.blank? && tags["musicbrainz_id"].blank? && tags["release_group_id"].blank?
      reason = entry.kind == "track" ? "missing_recording_evidence" : "missing_release_year"
      progress.record("musicbrainz", {}, outcome: "absent", reason: reason)
      count_identity(entry.kind, reason)
      return true
    end
    rows = nil
    expectations = members.includes(:file_metadata).to_h { |track| [track.id, CatalogEnrichmentIdentity.for(track)] } if entry.kind == "album"
    attempt(progress, "musicbrainz", id: tags["musicbrainz_id"], after: ->(stored, _) { enrich_album_tracks(stored, rows, embedded, expectations) if rows.present? }) do
      if entry.kind == "album"
        groups = if @discover_identities
          @music.album_groups([entry], { entry => tags }, strict: true)
        else
          @music.album_groups([entry], { entry => tags })
        end
        details, rows = @music.album_with_tracks(entry, tags, group: groups[entry])
        details
      else
        @discover_identities ? @music.details(entry, tags, group: nil, strict: true) : @music.details(entry, tags, group: nil)
      end
    end
    true
  end

  def enrich_album_tracks(album, rows, embedded, expectations)
    tracks = album.tracks.includes(:file_metadata).to_a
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
    state["next_slot"] = data["next_slot"] if data["next_slot"].is_a?(Integer) && (0...PRIORITY.size).cover?(data["next_slot"])
    state["identity_mode"] = true if data["identity_mode"] == true
    state["person_profiles"] = data["person_profiles"] if CatalogPersonProfileSchedule.valid_checkpoint?(data["person_profiles"])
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
