require "test_helper"
require "tmpdir"

class DailyCatalogEnrichmentTest < ActiveSupport::TestCase
  class Budget
    def available?(_) = true
    def counts = {}
    def cooldowns = {}
  end

  class Movies
    attr_reader :calls
    def initialize
      @calls = []
    end
    def wikidata(entries)
      raise "not sequential" unless entries.one?
      entry = entries.first
      @calls << entry.id
      { entry.id => { "input_id" => entry.catalog_imdb_id, "imdb_id" => entry.catalog_imdb_id, "url" => "https://www.wikidata.org/wiki/Q123", "genres" => ["Drama"], "countries" => ["Argentina"] } }
    end
  end

  class Wiki
    def verified_synopses(id)
      { "url" => "https://es.wikipedia.org/wiki/Obra", "translations" => { "es" => { "text" => "Sinopsis pública", "article" => "Obra", "language" => "es" } } }
    end
  end

  class Sources
    def verified_sources(entries)
      raise "not sequential" unless entries.one?
      entry = entries.first
      { entry.id => [{ media_identity: entry.wikidata_film_identity, provider: "rotten_tomatoes", origin: "wikidata", url: "https://www.rottentomatoes.com/m/obra", origin_url: "https://www.wikidata.org/wiki/Q123", rating: nil, rating_date: nil }] }
    end
  end

  class Music
    attr_reader :calls
    def initialize
      @calls = []
    end
    def album_groups(entries, _tags)
      raise "not sequential" unless entries.one?
      { entries.first => nil }
    end
    def album_with_tracks(entry, _tags, group:)
      @calls << entry.id
      [{ "url" => "https://musicbrainz.org/release-group/123", "genres" => ["Rock"] }, [
        { disc: 1, track: 1, title: "Tema", id: "de305d54-75b4-431b-adb2-eb6b9e546014", data: { "url" => "https://musicbrainz.org/recording/de305d54-75b4-431b-adb2-eb6b9e546014", "primary_title" => "Tema" } }
      ]]
    end
    def details(entry, _tags, group:)
      @calls << entry.id
      {}
    end
  end

  test "sequential daily run covers verified screens and records negative or successful progress without replacing manual data" do
    with_source do |source|
      first = film(source, "Faro", "tt1234567")
      second = film(source, "Costa", "tt1234568")
      unknown = film(source, "Unknown", nil)
      first.store_manual_metadata!({ "genres" => ["Tango"], "synopsis" => "Manual" })
      first.record_catalog_metadata("wikidata", { "genres" => ["Jazz"] }, input_id: first.catalog_imdb_id)
      # Force the existing provider snapshot beyond its no-URL TTL.
      travel 8.days do
        movies = Movies.new
        result = runner(source, movies: movies).call(limit: 1)
        assert_equal [first.id], movies.calls
        assert_equal 1, result[:inspected]
        assert_equal 1, result[:skipped_identity]
        assert_equal ["Jazz"], first.reload.imported_metadata.dig("wikidata", "genres")
        assert_equal ["Tango"], first.catalog_genres
        assert_equal "Manual", first.display_synopsis.fetch("text")
        assert_equal ["Argentina"], first.catalog_countries
        assert_equal "https://www.rottentomatoes.com/m/obra", first.external_film_sources.fetch("rotten_tomatoes").url
        assert_empty unknown.reload.imported_metadata

        next_movies = Movies.new
        runner(source, movies: next_movies).call(limit: 1)
        assert_equal [second.id], next_movies.calls
        assert_equal "Sinopsis pública", I18n.with_locale(:es) { second.reload.display_synopsis.fetch("text") }
        assert_equal 0, runner(source).call[:inspected]
      end
    end
  end

  test "stale identity is rejected and an unsuccessful attempt does not erase existing evidence" do
    with_source do |source|
      entry = film(source, "Faro", "tt1234567")
      entry.record_catalog_metadata("wikidata", { "url" => "https://www.wikidata.org/wiki/Q123", "genres" => ["Drama"] }, input_id: entry.catalog_imdb_id)
      progress = CatalogEnrichmentProgress.new(entry)
      assert progress.record("wikidata", {}, outcome: "error", input_id: entry.catalog_imdb_id)
      assert_equal ["Drama"], entry.reload.catalog_genres
      assert_not CatalogEnrichmentProgress.new(entry).due?("wikidata", now: Time.current)
      entry.update!(title: "Costa")
      assert_not progress.record("wikidata", { "genres" => ["Comedia"] }, outcome: "found", input_id: "tt1234567")
      assert_empty entry.reload.imported_metadata
      assert CatalogEnrichmentProgress.new(entry).due?("wikidata", now: Time.current)
    end
  end

  test "retyped entries during a provider request are discarded and remaining daily candidates continue" do
    with_source do |source|
      first = film(source, "First", "tt1234567")
      queued = film(source, "Queued", "tt1234568")
      next_film = film(source, "Next", "tt1234569")
      provider = Movies.new
      provider.define_singleton_method(:wikidata) do |entries|
        result = super(entries)
        if entries.first.id == first.id
          MediaItem.where(id: [first.id, queued.id]).update_all(kind: "video")
        end
        result
      end
      runner(source, movies: provider).call(limit: 3)
      assert_equal [first.id, next_film.id], provider.calls
      [first, queued].each do |stale|
        entry = MediaItem.find(stale.id)
        assert_instance_of Video, entry
        assert_empty entry.imported_metadata
        assert_empty entry.film_sources
        refute stale.record_catalog_metadata("wikidata", { "genres" => ["Stale"] })
      end
      assert_equal ["Argentina"], next_film.reload.catalog_countries
    end
  end

  test "retyped music candidates do not publish recording evidence or stop the following track" do
    with_source do |source|
      tracks = %w[First Queued Next].map do |name|
        Track.create!(source_key: source.key, relative_path: "#{name}.flac", category: "Music", title: name,
          search_text: name, byte_size: 1, file_modified_at: Time.current, scan_token: "test")
      end
      provider = Music.new
      provider.define_singleton_method(:details) do |entry, tags, group:|
        super(entry, tags, group: group)
        MediaItem.where(id: tracks.first(2).map(&:id)).update_all(kind: "video") if entry.id == tracks.first.id
        { "genres" => ["Rock"] }
      end
      runner(source, music: provider).call(limit: 3, music_only: true)
      assert_equal [tracks.first.id, tracks.last.id], provider.calls
      tracks.first(2).each { |track| assert_empty MediaItem.find(track.id).imported_metadata.fetch("musicbrainz", {}) }
      assert_equal ["Rock"], tracks.last.reload.catalog_genres
    end
  end

  test "album response enriches its uniquely matching recording without a separate query" do
    with_source do |source|
      album = MediaCollection.create!(kind: "album", source_key: source.key, relative_path: "album", category: "Música", title: "Disco", artist: "Artista", search_text: "disco", scan_token: "scan")
      track = MediaItem.create!(kind: "track", source_key: source.key, media_collection: album, relative_path: "album/track.flac", category: "Música", title: "Tema", artist: "Artista", disc: 1, track: 1, byte_size: 1, file_modified_at: Time.current, search_text: "tema", scan_token: "scan")
      music = Music.new
      runner(source, music: music).call
      assert_equal [album.id], music.calls
      assert_equal "https://musicbrainz.org/recording/de305d54-75b4-431b-adb2-eb6b9e546014", track.reload.imported_metadata.dig("musicbrainz", "url")
    end
  end

  test "embedded metadata catches up even after public provider succeeds and changes only with the file revision" do
    with_source do |source|
      album = MediaCollection.create!(kind:"album",source_key:source.key,relative_path:"album",category:"Música",title:"Disco",artist:"Artista",year:1994,search_text:"disco",scan_token:"scan")
      track = MediaItem.create!(kind:"track",source_key:source.key,media_collection:album,relative_path:"album/track.flac",category:"Música",title:"Tema",artist:"Artista",disc:1,track:1,byte_size:1,file_modified_at:Time.current,search_text:"tema",scan_token:"scan")
      file = MediaFileMetadata.create!(media_item:track,byte_size:track.byte_size,file_modified_at:track.file_modified_at,
        data:{"format"=>{"tags"=>{"GENRE"=>"Rock","PERFORMER"=>"Intérprete"}}})
      album.store_manual_metadata!({"genres"=>["Manual"],"credits"=>{"performer"=>[{"name"=>"Persona manual"}]}})
      [album,track].each { |entry| assert CatalogEnrichmentProgress.new(entry).record("musicbrainz",{"url"=>"https://musicbrainz.org/release/example"},outcome:"found") }
      music = Music.new
      result = runner(source,music:music).call
      assert_empty music.calls
      assert_equal ["Rock"],album.reload.imported_metadata.dig("embedded","genres")
      assert_equal [{"name"=>"Intérprete"}],album.imported_metadata.dig("embedded","credits","performer")
      assert_equal ["Manual"],album.catalog_genres
      assert_equal [{"name"=>"Persona manual"}],album.catalog_details[:credits]["performer"]
      assert_equal ["Rock"],track.reload.catalog_genres
      assert_equal 2,result[:inspected]
      stable = album.catalog_metadata
      assert_equal 0,runner(source,music:music).call[:inspected]
      assert_equal stable,album.reload.catalog_metadata
      file.update!(data:{"format"=>{"tags"=>{"GENRE"=>"Jazz"}}})
      runner(source,music:music).call
      assert_equal ["Jazz"],album.reload.imported_metadata.dig("embedded","genres")
      assert_empty album.imported_metadata.dig("embedded","credits","performer")
      assert_equal ["Manual"],album.catalog_genres
    end
  end

  test "local embedded evidence advances even while MusicBrainz cooldown blocks external lookup" do
    with_source do |source|
      album = MediaCollection.create!(kind:"album",source_key:source.key,relative_path:"album",category:"Música",title:"Disco",artist:"Artista",year:1994,search_text:"disco",scan_token:"scan")
      track = MediaItem.create!(kind:"track",source_key:source.key,media_collection:album,relative_path:"album/track.flac",category:"Música",title:"Tema",artist:"Artista",disc:1,track:1,byte_size:1,file_modified_at:Time.current,search_text:"tema",scan_token:"scan")
      MediaFileMetadata.create!(media_item:track,byte_size:track.byte_size,file_modified_at:track.file_modified_at,data:{"format"=>{"tags"=>{"GENRE"=>"Metal"}}})
      budget = Budget.new
      def budget.available?(_) = false
      music = Music.new
      result = DailyCatalogEnrichment.new(source,budget:budget,music:music).call
      assert_equal 2,result[:inspected]
      assert_empty music.calls
      assert_equal ["Metal"],album.reload.catalog_genres
      assert_equal ["Metal"],track.reload.catalog_genres
      assert_equal 0,DailyCatalogEnrichment.new(source,budget:budget,music:music).call[:inspected]
      assert_empty music.calls
    end
  end

  test "verified same-group downgrade and exact embedded correction replace stale edition evidence" do
    with_source do |source|
      group = "10000000-0000-4000-8000-000000000001"
      old_release = "10000000-0000-4000-8000-000000000002"
      corrected = "10000000-0000-4000-8000-000000000003"
      album = MediaCollection.create!(kind:"album",source_key:source.key,relative_path:"album",category:"Música",title:"Disco",artist:"Artista",year:1994,search_text:"disco",scan_token:"scan")
      old = {"url"=>"https://musicbrainz.org/release/#{old_release}","release_group_id"=>group,"credits"=>{"performer"=>[{"name"=>"Stale"}]}}
      assert CatalogEnrichmentProgress.new(album).record("musicbrainz",old,outcome:"found")
      current = {"url"=>"https://musicbrainz.org/release-group/#{group}","release_group_id"=>group,"genres"=>["Rock"]}
      assert CatalogEnrichmentProgress.new(album.reload).record("musicbrainz",current,outcome:"found")
      assert_equal current,album.reload.catalog_metadata_snapshot.content("musicbrainz")
      assert_empty album.catalog_details[:credits]["performer"]
      different = {"url"=>"https://musicbrainz.org/release-group/#{corrected}","release_group_id"=>corrected}
      refute CatalogEnrichmentProgress.new(album).record("musicbrainz",different,outcome:"found")
      assert_equal current,album.reload.catalog_metadata_snapshot.content("musicbrainz")
      assert CatalogEnrichmentProgress.new(album).record("embedded",{"release_group_id"=>corrected},outcome:"found")
      refute CatalogEnrichmentProgress.new(album.reload).record("musicbrainz",old,outcome:"found")
      assert_equal current,album.reload.catalog_metadata_snapshot.content("musicbrainz")
      refute CatalogEnrichmentProgress.new(album).record("musicbrainz",different.merge("url"=>"https://musicbrainz.org/release-group/#{group}"),outcome:"found")
      assert_equal current,album.reload.catalog_metadata_snapshot.content("musicbrainz")
      assert CatalogEnrichmentProgress.new(album.reload).record("musicbrainz",different,outcome:"found")
      assert_equal different,album.reload.catalog_metadata_snapshot.content("musicbrainz")
    end
  end

  test "targeted album enrichment inspects only that album and matching tracks, without moving cursor" do
    with_source do |source|
      albums = %w[Uno Dos].map do |title|
        MediaCollection.create!(kind:"album",source_key:source.key,relative_path:title,category:"Música",title:title,artist:"Artista",year:1994,search_text:title,scan_token:"scan")
      end
      tracks = albums.map do |album|
        MediaItem.create!(kind:"track",source_key:source.key,media_collection:album,relative_path:"#{album.title}/track.flac",category:"Música",title:"Tema",artist:"Artista",disc:1,track:1,byte_size:1,file_modified_at:Time.current,search_text:"tema",scan_token:"scan")
      end
      other_film = film(source,"Faro","tt1234567")
      state_file = Rails.root.join("storage","catalog-enrichment-#{source.key}.json")
      cursor = {"next_slot"=>2,"identity_mode"=>true}
      File.write(state_file,cursor.to_json)
      music = Music.new
      CatalogProviderLookupLock.synchronize do
        assert runner(source,music:music).call(album_id:albums.last.id)[:busy]
      end
      assert_empty music.calls
      result = runner(source,music:music).call(album_id:albums.last.id)
      assert_equal [albums.last.id],music.calls
      assert_equal 1,result[:inspected]
      assert_equal cursor,JSON.parse(File.read(state_file))
      assert_empty albums.first.reload.imported_metadata
      assert_empty tracks.first.reload.imported_metadata
      assert_empty other_film.reload.imported_metadata
      assert_equal ["Rock"],albums.last.reload.catalog_genres
      assert_equal "https://musicbrainz.org/recording/de305d54-75b4-431b-adb2-eb6b9e546014",tracks.last.reload.imported_metadata.dig("musicbrainz","url")
      assert_equal 0,runner(source,music:music).call(album_id:albums.last.id)[:inspected]
      assert_equal [albums.last.id],music.calls
    end
  end

  test "dedicated music pass shares the lock and budgets but never inspects video or changes general cursor" do
    with_source do |source|
      album = MediaCollection.create!(kind:"album",source_key:source.key,relative_path:"album",category:"Música",title:"Disco",artist:"Artista",year:1994,search_text:"disco",scan_token:"scan")
      track = MediaItem.create!(kind:"track",source_key:source.key,media_collection:album,relative_path:"album/track.flac",category:"Música",title:"Tema",artist:"Artista",disc:1,track:1,byte_size:1,file_modified_at:Time.current,search_text:"tema",scan_token:"scan")
      screen = film(source,"Faro","tt1234567")
      state_file = Rails.root.join("storage","catalog-enrichment-#{source.key}.json")
      cursor = {"next_slot"=>7,"identity_mode"=>true}
      File.write(state_file,cursor.to_json)
      music = Music.new
      movies = Movies.new
      CatalogProviderLookupLock.synchronize do
        assert runner(source,music:music,movies:movies).call(music_only:true,limit:20,requests:3)[:busy]
      end
      assert_empty music.calls
      result = runner(source,music:music,movies:movies).call(music_only:true,limit:20,requests:3)
      assert_equal [album.id],music.calls
      assert_empty movies.calls
      assert_empty screen.reload.imported_metadata
      assert_equal cursor,JSON.parse(File.read(state_file))
      assert_equal 2,result[:inspected]
      assert_equal "https://musicbrainz.org/recording/de305d54-75b4-431b-adb2-eb6b9e546014",track.reload.imported_metadata.dig("musicbrainz","url")
      assert_equal 0,runner(source,music:music,movies:movies).call(music_only:true,limit:20,requests:3)[:inspected]
      assert_raises(ArgumentError) { runner(source).call(music_only:true,requests:31) }
    end
  end

  test "failed and absent attempts rotate behind never-inspected works" do
    with_source do |source|
      failed = film(source, "Faro", "tt1234567")
      later = film(source, "Costa", "tt1234568")
      movies = Movies.new
      def movies.wikidata(entries)
        @calls << entries.first.id
        raise CatalogMetadataClient::Unavailable, "provider error"
      end
      assert_equal 1, runner(source, movies: movies).call(limit: 1)[:errors]
      assert_equal [failed.id], movies.calls
      replacement = Movies.new
      runner(source, movies: replacement).call(limit: 1)
      assert_equal [later.id], replacement.calls
      assert_equal "error", failed.reload.catalog_metadata_snapshot.enrichment_attempt("wikidata").fetch("outcome")
      assert_not CatalogEnrichmentProgress.new(failed).due?("wikidata", now: Time.current)
      travel 2.days do
        assert CatalogEnrichmentProgress.new(failed).due?("wikidata", now: Time.current)
      end
    end
  end

  test "episode lookups require the official parent and exact position" do
    with_source do |source|
      series = MediaCollection.create!(kind: "series", source_key: source.key, relative_path: "series", category: "Series", title: "Serie", search_text: "serie", scan_token: "scan")
      series.create_imdb_title_match!(imdb_id: "tt1234567", media_identity: series.imdb_match_identity)
      episode = MediaItem.create!(kind: "episode", source_key: source.key, media_collection: series, relative_path: "series/s1e1.mp4", category: "Series", title: "Uno", season: 1, episode: 1, byte_size: 2, file_modified_at: Time.current, search_text: "uno", scan_token: "scan")
      episode.create_imdb_title_match!(imdb_id: "tt1234568", media_identity: episode.imdb_match_identity)
      episode.record_catalog_metadata("imdb", { "match_identity" => episode.imdb_match_identity, "parent_imdb_id" => "tt9999999", "season_number" => 1, "episode_number" => 1 }, input_id: "tt1234568")
      assert_nil CatalogEnrichmentIdentity.screen(episode.reload)
      episode.record_catalog_metadata("imdb", { "match_identity" => episode.imdb_match_identity, "parent_imdb_id" => "tt1234567", "season_number" => 1, "episode_number" => 1 }, input_id: "tt1234568")
      assert_equal "tt1234568", CatalogEnrichmentIdentity.screen(episode.reload)
      movies = Movies.new
      runner(source, movies: movies).call
      assert_includes movies.calls, episode.id
      assert_equal ["Drama"], episode.reload.catalog_genres
      episode.update!(episode: 2)
      assert_nil CatalogEnrichmentIdentity.screen(episode.reload)
      assert_empty episode.catalog_genres
    end
  end

  test "a different provider entity cannot amend established nonempty evidence" do
    with_source do |source|
      entry = film(source, "Faro", "tt1234567")
      entry.record_catalog_metadata("wikidata", { "url" => "https://www.wikidata.org/wiki/Q123", "genres" => ["Drama"] }, input_id: entry.catalog_imdb_id)
      assert_not CatalogEnrichmentProgress.new(entry).record("wikidata", { "url" => "https://www.wikidata.org/wiki/Q456", "countries" => ["España"] }, outcome: "found", input_id: entry.catalog_imdb_id)
      assert_equal "https://www.wikidata.org/wiki/Q123", entry.reload.catalog_details.fetch(:sources).fetch("wikidata")
      assert_empty entry.catalog_countries
    end
  end

  test "an unchanged actual library scan does not reset collection attempt cooldown" do
    with_source do |source|
      root = Pathname(source.root)
      folder = root.join("Música", "Artista", "Disco")
      folder.mkpath
      folder.join("01 Tema.flac").write("synthetic")
      LibraryScan.new(source).call
      album = MediaCollection.in_source(source).find_by!(kind: "album")
      assert CatalogEnrichmentProgress.new(album).record("musicbrainz", {}, outcome: "absent")
      identity = CatalogEnrichmentIdentity.for(album.reload)
      travel 2.days do
        LibraryScan.new(source).call
        assert_equal identity, CatalogEnrichmentIdentity.for(album.reload)
        assert_not CatalogEnrichmentProgress.new(album).due?("musicbrainz", now: Time.current)
        folder.join("02 Segundo.flac").write("synthetic")
        LibraryScan.new(source).call
        assert_not_equal identity, CatalogEnrichmentIdentity.for(album.reload)
        assert CatalogEnrichmentProgress.new(album).due?("musicbrainz", now: Time.current)
      end
    end
  end

  test "one item runs rotate between categories across restarts instead of consuming only movies" do
    with_source do |source|
      film(source, "Faro", "tt1234567")
      film(source, "Costa", "tt1234568")
      series = MediaCollection.create!(kind: "series", source_key: source.key, relative_path: "series", category: "Series", title: "Serie", search_text: "serie", scan_token: "scan")
      series.create_imdb_title_match!(imdb_id: "tt1234569", media_identity: series.imdb_match_identity)
      movie_provider = Movies.new
      runner(source, movies: movie_provider).call(limit: 1)
      assert_equal 1, movie_provider.calls.size
      assert_empty series.reload.imported_metadata
      next_provider = Movies.new
      runner(source, movies: next_provider).call(limit: 1)
      assert_equal 1, next_provider.calls.size
      assert_empty series.reload.imported_metadata
      third_provider = Movies.new
      runner(source, movies: third_provider).call(limit: 1)
      assert_equal [series.id], third_provider.calls
      assert_equal ["Drama"], series.reload.catalog_genres
    end
  end

  test "legacy and daily imports cannot use the provider window simultaneously" do
    with_source do |source|
      entry = film(source, "Faro", "tt1234567")
      movies = Movies.new
      CatalogProviderLookupLock.synchronize do
        denied = runner(source, movies: movies).call
        assert denied[:busy]
        assert_empty movies.calls
        legacy = CatalogMetadataImport.new(source, movies: movies).refresh("films")
        assert_equal 0, legacy[:updated]
        assert legacy[:errors].any?
        assert_raises(WikipediaFilmSynopses::Unavailable) { WikipediaFilmSynopses.new(source).import }
        assert_raises(WikidataFilmSources::Unavailable) { WikidataFilmSources.new(source).refresh }
      end
      runner(source, movies: movies).call
      assert_equal [entry.id], movies.calls
    end
  end

  test "discovery mode persists a pending reason and later enriches an exact QID without claiming an IMDb match" do
    with_source do |source|
      entry = film(source, "Faro", nil)
      identity = Object.new
      identity.define_singleton_method(:discover) do |_entry|
        CatalogIdentityDiscovery::Result.new({ "provider" => "wikidata", "qid" => "Q123", "entity_url" => "https://www.wikidata.org/wiki/Q123", "evidence" => "exact_title_type_year" }, nil)
      end
      movies = Movies.new
      def movies.wikidata(entries, references:)
        entry = entries.first
        @calls << [entry.id, references[entry.id]]
        { entry.id => { "input_id" => "Q123", "url" => "https://www.wikidata.org/wiki/Q123", "genres" => ["Drama"] } }
      end
      first = DailyCatalogEnrichment.new(source, budget: Budget.new, identity_discovery: identity, movies: movies, wiki: Wiki.new, film_sources: Sources.new, music: Music.new).call(discover_identities: true)
      assert_equal 1, first[:identities_found]
      assert_equal "Q123", CatalogPublicIdentity.reference(entry.reload)
      assert_nil entry.official_imdb_match
      assert_nil entry.imdb_score
      assert_empty movies.calls
      second = DailyCatalogEnrichment.new(source, budget: Budget.new, identity_discovery: identity, movies: movies, wiki: Wiki.new, film_sources: Sources.new, music: Music.new).call(discover_identities: true)
      assert_equal [[entry.id, "Q123"]], movies.calls
      assert_operator second[:updated], :>=, 1
      assert_equal ["Drama"], entry.reload.catalog_genres
      assert_nil entry.catalog_imdb_id
    end
  end

  test "conflicting explicit episode identity remains absent with cooldown and no repeat network query" do
    with_source do |source|
      show = MediaCollection.create!(kind: "series", source_key: source.key, relative_path: "series", category: "Series", title: "Serie", search_text: "serie", scan_token: "scan")
      show.create_imdb_title_match!(imdb_id: "tt1234567", media_identity: show.imdb_match_identity)
      entry = MediaItem.create!(kind: "episode", source_key: source.key, media_collection: show, relative_path: "series/s1e1.mp4", category: "Series", title: "Episodio 1", season: 1, episode: 1, imdb_id: "tt7654321", byte_size: 2, file_modified_at: Time.current, search_text: "uno", scan_token: "scan")
      %w[wikidata wikipedia film_sources].each do |provider|
        assert CatalogEnrichmentProgress.new(show.reload).record(provider, {}, outcome: "found", input_id: "tt1234567")
      end
      calls = []
      client = Object.new
      client.define_singleton_method(:get) do |url, **|
        calls << url
        if url == MovieCatalogMetadata::WIKIDATA
          { "results" => { "bindings" => [] } }
        else
          { "meta" => { "id" => "tt1234567", "name" => "Serie", "type" => "series", "videos" => [{ "id" => "tt1234567:1:1", "season" => 1, "episode" => 1, "title" => "Llegada" }] } }
        end
      end
      build = -> { DailyCatalogEnrichment.new(source, budget: Budget.new, identity_discovery: CatalogIdentityDiscovery.new(client), movies: Movies.new, wiki: Wiki.new, film_sources: Sources.new, music: Music.new) }
      first = build.call.call(discover_identities: true)
      assert_equal 0, first[:identities_found]
      assert_equal 1, first[:identity_reasons]["explicit_episode_id_conflict"]
      assert_equal "absent", entry.reload.catalog_metadata_snapshot.enrichment_attempt("public_identity").fetch("outcome")
      assert_nil CatalogPublicIdentity.current(entry)
      assert_equal 2, calls.size
      second = build.call.call(discover_identities: true)
      assert_equal 0, second[:inspected]
      assert_equal 2, calls.size
    end
  end

  test "an unsuccessful daily lookup leaves legacy identity-free movie metadata visible" do
    with_source do |source|
      entry = film(source, "Faro", "tt1234567")
      entry.record_catalog_metadata("wikidata", { "genres" => ["Drama"], "credits" => { "director" => [{ "name" => "Ana" }] } })
      assert_equal ["Drama"], entry.reload.catalog_genres
      progress = CatalogEnrichmentProgress.new(entry)
      assert progress.record("wikidata", {}, outcome: "error", input_id: "tt1234567")
      assert_equal ["Drama"], entry.reload.catalog_genres
      assert_equal [{ "name" => "Ana" }], entry.catalog_details.fetch(:credits).fetch("director")
      assert_nil entry.catalog_metadata_snapshot.input_id("wikidata")
    end
  end

  test "legacy force refresh cannot overwrite a verified public-only work" do
    with_source do |source|
      entry = film(source, "Faro", nil)
      proof = { "provider" => "wikidata", "qid" => "Q123", "entity_url" => "https://www.wikidata.org/wiki/Q123", "evidence" => "exact_title_type_year", "kind" => entry.kind, "fingerprint" => CatalogPublicIdentity.fingerprint(entry) }
      progress = CatalogEnrichmentProgress.new(entry)
      assert progress.record("public_identity", proof, outcome: "found", input_id: "Q123")
      assert progress.record("wikidata", { "url" => "https://www.wikidata.org/wiki/Q123", "genres" => ["Drama"] }, outcome: "found", input_id: "Q123")
      entry.record_catalog_metadata("cinemeta", { "imdb_id" => "tt7654321", "genres" => ["Contradictorio"] }, input_id: "tt7654321")
      assert_equal ["Drama"], entry.reload.catalog_genres
      provider = Object.new
      provider.define_singleton_method(:wikidata) { |*| raise "No legacy provider call" }
      provider.define_singleton_method(:cinemeta) { |*| raise "No legacy provider call" }
      assert_equal 0, CatalogMetadataImport.new(source, movies: provider).refresh("films", force: true).fetch(:updated)
      assert_equal 0, WikipediaFilmSynopses.new(source).import
      assert_equal 0, WikidataFilmSources.new(source).refresh
      assert_equal ["Drama"], entry.reload.catalog_genres
      assert_equal "Q123", entry.catalog_metadata_snapshot.input_id("wikidata")
    end
  end

  private

  def with_source
    Dir.mktmpdir do |dir|
      source = MediaSource.new(location: dir)
      yield source
    ensure
      Rails.root.join("storage").glob("catalog-enrichment-#{source.key}.json*").each(&:delete) if source
    end
  end

  def film(source, title, imdb)
    entry = MediaItem.create!(kind: "movie", source_key: source.key, relative_path: "#{title}.mp4", category: "Películas", title: title,
      year: 2020, byte_size: 2, file_modified_at: Time.current, search_text: title.downcase, scan_token: "scan")
    entry.create_imdb_title_match!(imdb_id: imdb, media_identity: entry.imdb_match_identity) if imdb
    entry.reload
  end

  def runner(source, movies: Movies.new, music: Music.new)
    DailyCatalogEnrichment.new(source, budget: Budget.new, movies: movies, wiki: Wiki.new, film_sources: Sources.new, music: music)
  end
end
