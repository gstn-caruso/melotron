class StremioProtocol
  def initialize(manifest_url, video_origin, transport: StremioTransport.new)
    @endpoint = StremioEndpoint.parse(manifest_url)
    raise StremioTransport::Unavailable unless @endpoint&.path&.end_with?("/manifest.json")

    @video_origin = video_origin
    @transport = transport
  end

  def manifest
    @manifest ||= StremioManifest.new(@transport.get(@endpoint))
  end

  def catalog(type, id, query)
    entry = manifest.catalogs.find { it[:type] == type && it[:id] == id }
    return [] unless entry
    return [] if query.present? && !entry[:search] || query.blank? && entry[:required_search]

    search = "/search=#{URI.encode_uri_component(query.first(100))}" if query.present?
    data = fetch("catalog/#{type}/#{id}#{search}.json")
    StremioManifest.hashes(data["metas"]).filter_map { title(it, type) }
  end

  def meta(type, id)
    return unless StremioManifest::IMDB.match?(id.to_s) && manifest.supports?("meta", type, id)

    item = fetch("meta/#{type}/#{id}.json")["meta"]
    return unless item.is_a?(Hash) && item["id"] == id

    title(item, type)&.merge("episodes" => episodes(item, id))
  end

  def streams(type, id)
    pattern = type == "series" ? StremioManifest::EPISODE : StremioManifest::IMDB
    return [] unless pattern.match?(id.to_s) && manifest.supports?("stream", type, id)

    return [] unless @transport.public_origin?(@video_origin)

    StremioManifest.hashes(fetch("stream/#{type}/#{id}.json")["streams"]).filter_map { stream(it) }
  end

  private

  def fetch(path)
    uri = @endpoint.dup
    uri.path = @endpoint.path.delete_suffix("manifest.json") + path
    @transport.get(cinemeta_catalog_uri(path) || uri)
  end

  # The official popular/featured catalogs live on a dedicated, fixed
  # host. Use its documented route directly; never trust Location headers.
  def cinemeta_catalog_uri(path)
    return unless cinemeta?

    match = path.match(%r{\Acatalog/(movie|series)/(top|imdbRating)\.json\z})
    URI.parse("https://cinemeta-catalogs.strem.io/#{match[2]}/#{path}") if match
  end

  def cinemeta?
    @endpoint.to_s == "https://#{CinemetaIdentityLookup::HOST}/manifest.json"
  end

  def title(item, type)
    return unless item["type"] == type && StremioManifest::IMDB.match?(item["id"].to_s)
    return unless StremioManifest.text(item["name"]).present?

    { "id" => item["id"], "type" => type, "name" => StremioManifest.text(item["name"]),
      "description" => StremioManifest.text(item["description"]), "year" => StremioManifest.text(item["releaseInfo"]),
      "poster" => cinemeta? ? "https://#{CommercialPosters::POSTER_HOST}/poster/medium/#{item["id"]}/img" : nil }
  end

  def episodes(item, id)
    StremioManifest.hashes(item["videos"], limit: 1000).filter_map do |episode|
      episode_id = episode["id"].to_s
      next unless StremioManifest::EPISODE.match?(episode_id) && episode_id.start_with?("#{id}:")

      { id: episode_id, name: StremioManifest.text(episode["title"]).presence || episode_id }
    end
  end

  def stream(data)
    return if data.keys.intersect?(%w[infoHash externalUrl ytId behaviorHints drm proxyHeaders])
    uri = StremioEndpoint.parse(data["url"])
    return unless uri && StremioEndpoint.origin(uri) == @video_origin

    mime = { ".mp4" => "video/mp4", ".webm" => "video/webm" }[File.extname(uri.path).downcase]
    return unless mime

    { url: uri.to_s, mime: mime, name: StremioManifest.text(data["name"]).presence || "Video HTTPS" }
  end
end
