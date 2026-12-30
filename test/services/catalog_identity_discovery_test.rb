require "test_helper"
require "tmpdir"

class CatalogIdentityDiscoveryTest < ActiveSupport::TestCase
  class Client
    attr_reader :calls
    def initialize(&handler)
      @handler = handler
      @calls = []
    end
    def get(url, **params)
      @calls << [url, params]
      @handler.call(url, params)
    end
  end

  test "documentary QID needs exact title, year and documentary type; no IMDb claim is invented" do
    item = movie("Faro", kind: "video", category: "Documental", year: 2020)
    client = Client.new do |url, params|
      assert_equal MovieCatalogMetadata::WIKIDATA, url
      assert_includes params.fetch(:query), "wd:Q93204"
      assert_includes params.fetch(:query), '"Faro"@es'
      refute_includes params.fetch(:query), item.relative_path
      response(row("Q123", "Faro", 2020), row("Q124", "Faro", 2001))
    end
    result = CatalogIdentityDiscovery.new(client).discover(item)
    assert_equal "Q123", result.data["qid"]
    assert_nil result.data["imdb_id"]
    persist(item, result)
    assert_equal "Q123", CatalogPublicIdentity.reference(item.reload)
    assert_nil item.official_imdb_match
    assert_nil item.catalog_imdb_id
    assert_nil item.imdb_score
    assert_equal "https://www.wikidata.org/wiki/Q123", item.catalog_details.fetch(:sources).fetch("wikidata")
    item.update!(title: "Costa")
    assert_nil CatalogPublicIdentity.reference(item.reload)
  end

  test "ambiguous exact matches never lead to provider guessing" do
    item = movie("Faro", year: 2020)
    client = Client.new { |_, _| response(row("Q123", "Faro", 2020, "tt1234567"), row("Q124", "Faro", 2020, "tt7654321")) }
    result = CatalogIdentityDiscovery.new(client).discover(item)
    assert_equal "ambiguous", result.reason
    assert_empty result.data
    assert_equal 1, client.calls.size
  end

  test "yearless series requires two distinct exact numbered episode names" do
    show = series("Faro")
    first = episode(show, 1, "Llegada")
    second = episode(show, 2, "Viaje")
    client = series_client([video(1, "Llegada"), video(2, "Viaje"), video(3, "Salida")])
    discovery = CatalogIdentityDiscovery.new(client)
    result = discovery.discover(show)
    assert_equal "exact_title_type_two_episodes", result.data["evidence"]
    persist(show, result)
    assert_equal "tt1234567", CatalogPublicIdentity.reference(show.reload)
    assert_nil show.official_imdb_match
    assert_nil show.catalog_imdb_id

    entry = episode(show, 3, "Episodio 3")
    # A new episode does not invalidate the two exact existing anchors.
    assert_equal "tt1234567", CatalogPublicIdentity.reference(show.reload)
    found = discovery.discover(entry)
    assert_equal "tt1234567:1:3", found.data["episode_ref"]
    assert_equal "Salida", found.data["primary_title"]
    assert_nil found.data["imdb_id"]
    persist(entry, found)
    assert_nil entry.reload.imdb_score
    assert_nil CatalogPublicIdentity.reference(entry)
    assert_equal "Salida", CatalogPublicIdentity.current(entry).fetch("primary_title")
    cards = SeriesEpisodes.new(show.reload, entries: [first, second, entry], progress: {}, ratings: ImdbEpisodeRatings.new(show, [first, second, entry]), requested: "1")
    assert_equal "3. Salida", cards.rows.last.label
    assert_nil cards.rows.last.imdb_score
    entry.update!(episode: 4)
    assert_nil CatalogPublicIdentity.current(entry.reload)
    first.update!(title: "Distinto")
    assert_nil CatalogPublicIdentity.reference(show.reload)

    weak = series("Faro", path: "other")
    episode(weak, 1, "Llegada")
    assert_equal "insufficient_series_evidence", CatalogIdentityDiscovery.new(client).discover(weak).reason
  end

  test "explicit rejection and missing parent or position stay pending; no network" do
    item = movie("Faro", year: 2020)
    item.imdb_match_decisions.create!(imdb_id: "tt1234567", status: "rejected", media_identity: item.imdb_match_identity)
    show = series("Faro")
    entry = episode(show, 1, "Llegada")
    client = Client.new { raise "Unexpected query" }
    lookup = CatalogIdentityDiscovery.new(client)
    assert_equal "rejected_identity", lookup.discover(item.reload).reason
    assert_equal "missing_parent_identity", lookup.discover(entry).reason
    assert_empty client.calls
  end

  test "QID parent can identify an episode only by explicit season and local ordinal" do
    show = series("Faro")
    show.update!(year: 2020)
    entry = episode(show, 2, "Viaje")
    parent = CatalogIdentityDiscovery::Result.new({ "provider" => "wikidata", "qid" => "Q123", "entity_url" => "https://www.wikidata.org/wiki/Q123", "evidence" => "exact_title_type_year" }, nil)
    persist(show, parent)
    client = Client.new do |url, params|
      assert_equal MovieCatalogMetadata::WIKIDATA, url
      assert_includes params.fetch(:query), "wd:Q123 AS ?parent"
      assert_includes params.fetch(:query), 'ps:P179 ?season; pq:P1545 "2"'
      values = { "parent" => "http://www.wikidata.org/entity/Q123", "season" => "http://www.wikidata.org/entity/Q456", "work" => "http://www.wikidata.org/entity/Q789", "title" => "Viaje" }
      response(values.transform_values { |value| { "value" => value } })
    end
    result = CatalogIdentityDiscovery.new(client).discover(entry.reload)
    assert_equal "Q789", result.data["qid"]
    assert_equal "Q456", result.data["season_qid"]
    persist(entry, result)
    assert_equal "Q789", CatalogPublicIdentity.reference(entry.reload)
    assert_nil entry.imdb_score
    show.update!(title: "Costa")
    assert_nil CatalogPublicIdentity.reference(entry.reload)
  end

  test "generic video extras do not fall back to a broad film identity search" do
    client = Client.new { raise "Unsupported video must not query" }
    ["Películas", "Extras", "OVA"].each do |category|
      item = movie("Extras #{category}", kind: "video", category: category, year: 2020)
      assert_equal "unsupported_video_type", CatalogIdentityDiscovery.new(client).discover(item).reason
    end
    assert_empty client.calls
  end

  test "explicit episode IMDb identifier cannot be replaced by a conflicting remote or synthetic ID" do
    show = series("Faro")
    show.create_imdb_title_match!(imdb_id: "tt1234567", media_identity: show.imdb_match_identity)
    entry = episode(show, 1, "Episodio 1")
    entry.update!(imdb_id: "tt7654321")
    ["tt8888888", "tt1234567:1:1"].each do |remote|
      client = Client.new do |url, _|
        url == MovieCatalogMetadata::WIKIDATA ? response : { "meta" => { "id" => "tt1234567", "name" => "Faro", "type" => "series", "videos" => [video(1, "Llegada").merge("id" => remote)] } }
      end
      result = CatalogIdentityDiscovery.new(client).discover(entry.reload)
      assert_equal "explicit_episode_id_conflict", result.reason
      assert_empty result.data
      assert_equal 2, client.calls.size
    end
  end

  test "MusicBrainz strict mode cannot replace a missing embedded release ID or unknown year" do
    album = MediaCollection.create!(source_key: "discovery", relative_path: "music", kind: "album", category: "Música", title: "Disco", artist: "Artista", year: 2020, scan_token: "scan", search_text: "disco")
    id = "de305d54-75b4-431b-adb2-eb6b9e546014"
    missing_id = "de305d54-75b4-431b-adb2-eb6b9e546015"
    candidate = { "id" => id, "title" => "Disco", "artist-credit" => [{ "name" => "Artista" }] }
    client = Client.new { |_, _| { "release-groups" => [candidate] } }
    provider = MusicBrainzCatalogMetadata.new(client)
    provider.define_singleton_method(:sleep) { |_| }
    assert_nil provider.album_groups([album], { album => {} }, strict: true)[album]
    candidate["first-release-date"] = "2020-01-01"
    assert_equal id, provider.album_groups([album], { album => {} }, strict: true)[album]["id"]
    assert_nil provider.album_groups([album], { album => { "release_group_id" => missing_id } }, strict: true)[album]
  end

  private

  def persist(entry, result)
    assert result.data.present?, result.reason
    progress = CatalogEnrichmentProgress.new(entry.reload)
    data = result.data.merge("kind" => entry.kind, "fingerprint" => CatalogPublicIdentity.fingerprint(entry))
    assert progress.record("public_identity", data, outcome: "found", input_id: data["qid"] || data["imdb_id"] || data["episode_ref"])
  end

  def row(qid, title, year, imdb = nil)
    { "work" => "http://www.wikidata.org/entity/#{qid}", "title" => title, "year" => year.to_s, "imdb" => imdb }.compact.transform_values { |value| { "value" => value } }
  end

  def response(*rows) = { "results" => { "bindings" => rows } }

  def series_client(videos)
    Client.new do |url, _|
      if url.include?("/catalog/")
        { "metas" => [{ "id" => "tt1234567", "name" => "Faro", "type" => "series", "releaseInfo" => "2020" }] }
      else
        { "meta" => { "id" => "tt1234567", "name" => "Faro", "type" => "series", "releaseInfo" => "2020", "videos" => videos } }
      end
    end
  end

  def video(number, title)
    { "id" => "tt1234567:1:#{number}", "season" => 1, "episode" => number, "title" => title, "overview" => "Resumen sintético" }
  end

  def movie(title, kind: "movie", category: "Películas", year: nil)
    MediaItem.create!(source_key: "discovery", relative_path: "private/path/#{title}.mp4", kind: kind, category: category, title: title, year: year,
      scan_token: "scan", search_text: title, byte_size: 1, file_modified_at: Time.current)
  end

  def series(title, path: "series")
    MediaCollection.create!(source_key: "discovery", relative_path: path, kind: "series", category: "Series", title: title, scan_token: "scan", search_text: title)
  end

  def episode(show, number, title)
    MediaItem.create!(source_key: show.source_key, media_collection: show, relative_path: "#{show.relative_path}/#{number}.mp4", kind: "episode", category: "Series", title: title, season: 1, episode: number,
      scan_token: "scan", search_text: title, byte_size: 1, file_modified_at: Time.current)
  end
end
