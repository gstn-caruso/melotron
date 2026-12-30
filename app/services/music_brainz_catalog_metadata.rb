class MusicBrainzCatalogMetadata
  class Busy < CatalogMetadataClient::Unavailable; end

  ENDPOINT = "https://musicbrainz.org/ws/2".freeze
  RELEASE_INCLUDES = "recordings+release-groups+artist-credits+artist-rels+recording-level-rels+genres+tags+labels".freeze
  RELATIONSHIP_GROUPS = {
    "instrument" => "performer", "vocal" => "performer", "performer" => "performer", "performing orchestra" => "performer",
    "conductor" => "conductor", "chorus master" => "conductor", "composer" => "composer",
    "arranger" => "arranger", "instrument arranger" => "arranger", "vocal arranger" => "arranger",
    "producer" => "producer", "executive producer" => "producer", "music director" => "director"
  }.freeze
  PERSONAL_TAGS = /\A(?:owned|i own this|collection|favorites?|favourites?|cd|vinyl|\d{4})\z/i

  def initialize(client = CatalogMetadataClient.new)
    @client = client
  end

  def album_groups(albums, embedded, strict: false)
    clauses = albums.filter_map do |album|
      tags = embedded.fetch(album)
      next if musicbrainz_id?(tags["release_group_id"]) || musicbrainz_id?(tags["musicbrainz_id"])

      if album.artist.present?
        "(releasegroup:#{phrase(album.title)} AND artist:#{phrase(album.artist)})"
      end
    end
    return {} if clauses.empty?

    results = Array(request("release-group/", query: clauses.uniq.join(" OR "), limit: 100)&.fetch("release-groups", []))
    albums.to_h do |album|
      tags = embedded.fetch(album)
      [album, (match(album, results, strict: strict) unless musicbrainz_id?(tags["release_group_id"]) || musicbrainz_id?(tags["musicbrainz_id"]))]
    end
  end

  def details(entry, embedded, group: nil, strict: false)
    id = embedded["musicbrainz_id"]
    entry.kind == "album" ? album_details(id, group, embedded_group_id: embedded["release_group_id"]) : track_details(entry, id, strict: strict)
  end

  def album_with_tracks(entry, embedded, group: nil)
    track_rows = []
    details = album_details(embedded["musicbrainz_id"], group, embedded_group_id: embedded["release_group_id"], track_rows: track_rows)
    [details, track_rows]
  end

  private

  def album_details(id, group, embedded_group_id: nil, track_rows: nil)
    embedded_group_id = nil unless musicbrainz_id?(embedded_group_id)
    if id
      release = request("release/#{id}", inc: RELEASE_INCLUDES)
      return {} unless release && release["id"] == id

      group_id = release.dig("release-group", "id")
      return {} if embedded_group_id && embedded_group_id != group_id

      group = release_group(group_id)
    elsif embedded_group_id || group
      group_id = embedded_group_id || group["id"]
      group = release_group(group_id)
      return {} unless group

      # A group may contain different recordings, personnel and editions.
      # Only a unique official release is safe without an embedded release ID.
      editions = Array(group["releases"]).select { |record| record["status"] == "Official" && musicbrainz_id?(record["id"]) }
      if editions.one?
        edition_id = editions.first.fetch("id")
        release = request("release/#{edition_id}", inc: RELEASE_INCLUDES)
        return {} if release && (release["id"] != edition_id || release.dig("release-group", "id") != group_id)
      end
    end
    group ||= {}
    release ||= {}
    if track_rows && release.present?
      Array(release["media"]).each do |medium|
        Array(medium["tracks"]).each do |track|
          recording = track["recording"] || {}
          next unless musicbrainz_id?(recording["id"])

          credits = artist_credits(recording).merge(relationship_credits(recording.fetch("relations", recording.fetch("relationships", []))))
          data = metadata("recording", recording["id"], [recording], credits, nil).merge("recording_id" => recording["id"])
          track_rows << { disc: medium["position"], track: track["position"], title: track["title"] || recording["title"],
            id: recording["id"], data: data }
        end
      end
    end
    recordings = Array(release["media"]).flat_map { |medium| medium.fetch("tracks", []) }
      .filter_map { |track| track["recording"] }
    credits = artist_credits(release.presence || group)
    relationships = [release, *recordings].flat_map { |record| record.fetch("relations", record.fetch("relationships", [])) }
    credits.merge!(relationship_credits(relationships))
    source_type, source_id = release.present? ? ["release", release["id"]] : ["release-group", group["id"]]
    return {} unless musicbrainz_id?(source_id)

    data = metadata(source_type, source_id, [group, release], credits, id)
    group_id = release.dig("release-group", "id") || group["id"]
    data["release_group_id"] = group_id if musicbrainz_id?(group_id)
    if release.present?
      labels = Array(release["label-info"]).filter_map do |record|
        next unless record.is_a?(Hash) && record["label"].is_a?(Hash)

        name = record["label"]["name"]
        name.squish.presence if name.is_a?(String)
      end.uniq.first(24)
      data["record_labels"] = labels if labels.any?
    end
    data
  end

  def release_group(id)
    return unless musicbrainz_id?(id)

    group = request("release-group/#{id}", inc: "releases+genres+tags+artist-credits")
    group if group&.fetch("id", nil) == id
  end

  def track_details(entry, id, strict: false)
    input_id = id
    if !id && entry.artist.present?
      query = "recording:#{phrase(entry.title)} AND artist:#{phrase(entry.artist)}"
      recordings = Array(request("recording/", query: query, limit: 25)&.fetch("recordings", []))
      id = match(entry, recordings, strict: strict)&.fetch("id", nil)
    end
    return {} unless musicbrainz_id?(id)

    recording = request("recording/#{id}", inc: "genres+tags+artist-credits+artist-rels")
    return {} unless recording && recording["id"] == id

    credits = artist_credits(recording).merge(relationship_credits(recording.fetch("relations", recording.fetch("relationships", []))))
    metadata("recording", id, [recording], credits, input_id).merge("recording_id" => id)
  end

  def match(entry, results, strict: false)
    return if entry.artist.blank?

    matches = results.select do |record|
      names = Array(record["artist-credit"]).flat_map { |credit| [credit["name"], credit.dig("artist", "name")] }
      MediaText.normalize(record["title"]) == MediaText.normalize(entry.title) &&
        names.any? { |name| MediaText.normalize(name) == MediaText.normalize(entry.artist) } &&
        musicbrainz_id?(record["id"]) && record["video"] != true
    end
    same_year = matches.select { |record| MediaText.year(record["first-release-date"]) == entry.year } if entry.year
    return same_year.first if same_year&.one?
    return if strict

    matches.first if matches.one? && (!entry.year || MediaText.year(matches.first["first-release-date"]).nil?)
  end

  def phrase(value)
    escaped = value.gsub(/["\\]/) { |character| "\\#{character}" }
    "\"#{escaped}\""
  end

  def artist_credits(data)
    people = Array(data["artist-credit"]).filter_map do |credit|
      name = credit["name"].presence || credit.dig("artist", "name")
      id = credit.dig("artist", "id")
      { "name" => name, "musicbrainz_id" => (id.downcase if musicbrainz_id?(id)) }.compact if name.present?
    end
    { "artist" => people }
  end

  def relationship_credits(relationships)
    relationships.each_with_object({}) do |relation, credits|
      group = RELATIONSHIP_GROUPS[relation["type"]]
      name = relation["target-credit"].presence || relation.dig("artist", "name")
      next unless group && name.present? && relation["artist"]

      role = Array(relation["attributes"]).join(", ").presence if group == "performer"
      (credits[group] ||= []) << { "name" => name, "role" => role }.compact
    end.transform_values(&:uniq)
  end

  def metadata(source_type, source_id, records, credits, embedded_id)
    genres = records.flat_map { |record| tag_names(record["genres"]) }.uniq
    tags = records.flat_map { |record| tag_names(record["tags"]) }.uniq - genres
    title = records.reverse_each.filter_map { |record| record["title"].presence if record["title"].is_a?(String) }.first
    year = records.filter_map { |record| MediaText.year(record["first-release-date"] || record["date"]) }.first
    length = Float(records.first["length"], exception: false) if source_type == "recording"
    runtime = length / 60_000 if length&.finite? && length.positive?
    { "url" => "https://musicbrainz.org/#{source_type}/#{source_id}", "musicbrainz_id" => embedded_id,
      "primary_title" => title, "start_year" => year, "runtime_minutes" => runtime,
      "genres" => genres, "tags" => tags, "credits" => credits }.compact
  end

  def tag_names(tags)
    Array(tags).select { |tag| tag["count"].to_i.positive? && tag["name"].present? }
      .sort_by { |tag| -tag["count"].to_i }.pluck("name").reject { |name| name.match?(PERSONAL_TAGS) }.first(24)
  end

  def musicbrainz_id?(value)
    EmbeddedAudioMetadata::MUSICBRAINZ_ID.match?(value.to_s)
  end

  def request(path, **parameters)
    attempts = 0
    url = "#{ENDPOINT}/#{path}"
    begin
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      wait = @next_request.to_f - now
      sleep(wait) if wait.positive?
      @next_request = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 1.1
      data = @client.get(url, fmt: "json", **parameters)
      raise CatalogMetadataClient::Unavailable, "MusicBrainz: invalid response" unless data.nil? || data.is_a?(Hash)
      if data&.key?("error")
        message = data.fetch("error")
        error_class = message.to_s.match?(/currently busy/i) ? Busy : CatalogMetadataClient::Unavailable
        raise error_class, "MusicBrainz: #{message}"
      end

      data
    rescue CatalogMetadataClient::Moved => error
      destination = URI.join(url, error.location.to_s)
      raise unless attempts < 2 && destination.to_s.start_with?("#{ENDPOINT}/") && destination.to_s != url

      attempts += 1
      url = destination.to_s
      retry
    rescue CatalogMetadataClient::Unavailable => error
      attempts += 1
      raise unless attempts < 3 && (error.is_a?(Busy) || [429, 503].include?(error.status))

      sleep(2 * attempts)
      retry
    end
  end
end
