require "test_helper"
require "tmpdir"

class CatalogMetadataTest < ActionDispatch::IntegrationTest
  test "shows imported film credits and suggests only related available local films" do
    with_source do |root, source|
      %w[Faro Costa Puerto].each { |name| root.join("#{name} (2020).mp4").write("video") }
      root.join("Faro (2020).nfo").write(<<~XML)
        <movie><genre>Drama</genre><uniqueid type="imdb">tt0133093</uniqueid></movie>
      XML
      LibraryScan.new(source).call
      films = MediaItem.in_source(source).index_by(&:title)
      registry = Object.new
      registry.define_singleton_method(:wikidata) do |batch|
        batch.to_h do |film|
          details = case film.title
          when "Faro"
            { "url" => "https://www.wikidata.org/wiki/Q83495", "tags" => ["Navegación"], "credits" => {
              "director" => [{ "name" => "Ana López" }], "cast" => [{ "name" => "Sol Rey", "role" => "Capitana" }] } }
          else
            { "genres" => ["Drama"], "tags" => ["Navegación"] }
          end
          [film.id, details]
        end
      end
      registry.define_singleton_method(:cinemeta) { |_| {} }
      assert_equal 3, CatalogMetadataImport.new(source, movies: registry).refresh("films").fetch(:updated)
      assert_equal 0, CatalogMetadataImport.new(source, movies: registry).refresh("films").fetch(:updated)
      films.fetch("Puerto").update!(available: false)
      outside = films.fetch("Costa").dup
      outside.assign_attributes(source_key: "other-library", title: "Mar")
      outside.catalog_metadata["identity"] = outside.catalog_identity
      outside.save!

      get media_item_path(films.fetch("Faro")), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".catalog-credits dd", text: "Ana López"
      assert_select ".catalog-credits dd", text: "Sol Rey (Capitana)"
      assert_select "#related-media-title", text: "Películas relacionadas"
      assert_select '[aria-labelledby="related-media-title"] .media-card', count: 1
      assert_select '[aria-labelledby="related-media-title"] .media-card[href=?]', media_item_path(films.fetch("Costa"))

      root.join("Faro (2020).nfo").write("<movie><title>Otro título</title></movie>")
      LibraryScan.new(source).call
      get media_item_path(films.fetch("Faro")), headers: { "Accept-Language" => "es" }
      assert_select ".catalog-credits dd", text: "Ana López", count: 0
    end
  end

  test "bounded import advances through pending films without altering local metadata" do
    with_source do |root, source|
      %w[Faro Costa Puerto].each { |name| root.join("#{name} (2020).mp4").write("video") }
      root.join("Faro (2020).nfo").write("<movie><genre>Drama</genre><plot>Sinopsis local</plot></movie>")
      LibraryScan.new(source).call
      registry = Object.new
      registry.define_singleton_method(:wikidata) do |batch|
        batch.to_h { |film| [film.id, { "url" => "https://www.wikidata.org/wiki/Q123", "genres" => ["Aventura"] }] }
      end
      registry.define_singleton_method(:cinemeta) { |_| {} }
      import = CatalogMetadataImport.new(source, movies: registry)
      coverage = CatalogMetadataCoverage.new(source)
      before = coverage.report.fetch("movie")

      assert_equal 1, import.refresh("films", limit: 1).fetch(:updated)
      assert_equal 1, coverage.report.fetch("movie").dig(:sources, "wikidata")
      assert_equal 2, import.refresh("films", limit: 2).fetch(:updated)
      assert_equal 0, import.refresh("films", limit: 2).fetch(:updated)
      assert_equal 3, coverage.report.fetch("movie").dig(:fields, :genres, :covered)
      assert_equal 1, before.dig(:fields, :genres, :covered)
      film = MediaItem.in_source(source).find_by!(title: "Faro")
      assert_equal ["Drama"], film.genres
      assert_equal "Sinopsis local", film.description
      assert_equal ["Drama", "Aventura"], film.catalog_genres
    end
  end

  test "shows MusicBrainz credits and album recommendations below the player" do
    with_source do |root, source|
      %w[Bruma Oleaje].each do |title|
        folder = root.join("Música", "Artista", title)
        folder.mkpath
        folder.join("01 Tema.flac").write("audio")
      end
      LibraryScan.new(source).call
      tracks = MediaItem.in_source(source).in_playback_order.to_a
      tracks.each do |track|
        MediaFileMetadata.create!(media_item: track, byte_size: track.byte_size, file_modified_at: track.file_modified_at,
          data: { "format" => { "tags" => { "GENRE" => "rock", "CONDUCTOR" => "Sol Rey" }, "duration" => "120" } })
      end
      provider = Object.new
      provider.define_singleton_method(:album_groups) { |_, _| {} }
      provider.define_singleton_method(:details) do |_, _, group:|
        { "url" => "https://musicbrainz.org/", "tags" => ["art rock"], "credits" => {
          "performer" => [{ "name" => "Ana López", "role" => "guitarra" }] } }
      end
      assert_equal 2, CatalogMetadataImport.new(source, music: provider).refresh("music").fetch(:updated)
      first, second = tracks
      get media_item_path(first, reproducir: 1), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".catalog-credits dd", text: "Ana López (guitarra)"
      assert_select ".catalog-credits dd", text: "Sol Rey"
      assert_select "#related-media-title", text: "Música relacionada"
      assert_select '[aria-labelledby="related-media-title"] .external-discovery-item', count:0
      assert_select '[aria-labelledby="related-media-title"] p',text:"Todavía no hay relaciones verificadas para esta obra."
      seed=first.media_collection
      target=second.media_collection
      plan=LocalMusicRelationPlan.create!(source_key:source.key,reference:LocalMusicRelationsInput.reference(seed),state:"pending",request_token:"fixture")
      model=Object.new
      model.define_singleton_method(:allows?) { |_| true }
      model.define_singleton_method(:generate) do |input|
        {"selections"=>[{"ref"=>LocalMusicRelationsInput.reference(target),"evidence"=>[0]}]}
      end
      GenerateLocalMusicRelationsJob.new.perform(plan.id,"fixture",model:model)
      assert_equal "completed",plan.reload.state
      get media_item_path(first,reproducir:1),headers:{"Accept-Language"=>"es"}
      assert_response :success
      assert_select '[aria-labelledby="related-media-title"] a[href=?]',media_collection_path(target)
      assert_select '[aria-labelledby="related-media-title"] .external-discovery-reason',count:1
      assert_select '[aria-labelledby="related-media-title"] .external-discovery-item',count:1
      target.update!(available:false)
      get media_item_path(first,reproducir:1),headers:{"Accept-Language"=>"es"}
      assert_select '[aria-labelledby="related-media-title"] .external-discovery-item',count:0

      get media_collection_path(first.media_collection), headers: { "Accept-Language" => "en" }
      assert_response :success
      assert_select "#related-media-title", text: "Related music"
    end
  end

  test "daily targeted album displays current embedded tags and attributed researched credits in the player" do
    with_source do |root, source|
      folder = root.join("Música","Artista","Disco")
      folder.mkpath
      folder.join("01 Tema.flac").write("audio")
      LibraryScan.new(source).call
      track = MediaItem.in_source(source).find_by!(kind:"track")
      album = track.media_collection
      MediaFileMetadata.create!(media_item:track,byte_size:track.byte_size,file_modified_at:track.file_modified_at,
        data:{"format"=>{"tags"=>{"GENRE"=>"Metal"},"duration"=>"120"}})
      assert CatalogEnrichmentProgress.new(album).record("musicbrainz",{"url"=>"https://musicbrainz.org/release/example","record_labels"=>["Sello independiente"]},outcome:"found")
      assert CatalogEnrichmentProgress.new(album.reload).record("metal_archives",{"url"=>"https://www.metal-archives.com/albums/Artist/Disco/123","credits"=>{"performer"=>[{"name"=>"Ana","role"=>"guitarra"}]}},outcome:"found")
      provider = Object.new
      provider.define_singleton_method(:album_groups) { |*| raise "already fresh" }
      result = DailyCatalogEnrichment.new(source,music:provider).call(album_id:album.id)
      assert_equal 1,result[:inspected]
      get media_item_path(track,reproducir:1),headers:{"Accept-Language"=>"es"}
      assert_response :success
      assert_select ".catalog-credits dd",text:"Metal"
      assert_select ".catalog-credits dd",text:"Sello independiente"
      assert_select ".catalog-credits dd",text:"Ana (guitarra)"
      assert_select ".catalog-credit-sources a[href=?]","https://www.metal-archives.com/albums/Artist/Disco/123",text:"Metal Archives"
      assert_equal 0,DailyCatalogEnrichment.new(source,music:provider).call(album_id:album.id)[:inspected]
    end
  end

  test "continuation can pass a failing first title without clearing its error or pretending it is fresh" do
    with_source do |root, source|
      %w[Faro Costa Puerto].each { |name| root.join("#{name} (2020).mp4").write("video") }
      LibraryScan.new(source).call
      first = MediaItem.in_source(source).order(:id).first
      provider = Object.new
      provider.define_singleton_method(:cinemeta) do |film|
        raise CatalogMetadataClient::Unavailable, "unavailable" if film.id == first.id

        { "url" => "https://www.imdb.com/title/tt1234567/" }
      end
      provider.define_singleton_method(:wikidata) { |_| {} }
      importer = CatalogMetadataImport.new(source, movies: provider)

      result = importer.refresh("films", limit: 1)
      assert_equal ["unavailable"], result.fetch(:errors)
      assert_equal "movie:#{first.id}", result.fetch(:next_cursor)
      assert_not first.reload.catalog_metadata_snapshot.fresh?("cinemeta", at: Time.current)
      result = importer.refresh("films", limit: 2, after: result.fetch(:next_cursor))
      assert_equal 2, result.fetch(:updated)
      assert_empty result.fetch(:errors)
      assert_equal ["unavailable"], importer.refresh("films", limit: 1).fetch(:errors)
    end
  end

  test "provider credits tied to another IMDb identity are hidden and reimported despite their freshness" do
    with_source do |root, source|
      root.join("Faro (2020).mp4").write("video")
      LibraryScan.new(source).call
      film = MediaItem.in_source(source).first
      old = { "imdb_id" => "tt1234567", "url" => "https://www.imdb.com/title/tt1234567/",
        "credits" => { "director" => [{ "name" => "Wrong director" }] } }
      %w[cinemeta wikidata].each { |provider| film.record_catalog_metadata(provider, old) }
      assert_equal 1, CatalogMetadataCoverage.new(source).report.fetch("movie").dig(:fields, :credits, :covered)
      film.create_imdb_title_match!(imdb_id: "tt7654321", media_identity: film.imdb_match_identity)
      film.reload

      assert_empty film.imported_metadata
      assert_equal 0, CatalogMetadataCoverage.new(source).report.fetch("movie").dig(:fields, :credits, :covered)
      assert_equal 0, CatalogMetadataCoverage.new(source).report.fetch("movie").dig(:sources, "cinemeta")

      provider = Object.new
      verified = { "imdb_id" => "tt7654321", "url" => "https://www.imdb.com/title/tt7654321/",
        "credits" => { "director" => [{ "name" => "Right director" }] } }
      provider.define_singleton_method(:cinemeta) { |_| verified }
      provider.define_singleton_method(:wikidata) { |batch| batch.to_h { |entry| [entry.id, verified] } }
      assert_equal 1, CatalogMetadataImport.new(source, movies: provider).refresh("films", limit: 1).fetch(:updated)
      assert_equal [{ "name" => "Right director" }], film.reload.catalog_details.dig(:credits, "director")
      get media_item_path(film)
      assert_response :success
      assert_select ".catalog-credits dd", text: "Right director"
      assert_select ".catalog-credits dd", text: "Wrong director", count: 0
    end
  end

  test "series detail hides provider credits from a previous official input until a bounded refresh" do
    with_source do |root, source|
      folder = root.join("Series", "Faro")
      folder.mkpath
      folder.join("S01E01.mp4").write("video")
      LibraryScan.new(source).call
      series = MediaCollection.in_source(source).sole
      catalog = ImdbCatalog.new(source)
      catalog.publish_verified_match(series, ImdbCatalog::Match.new("tt1234567", 7.1, {}))
      provider = Object.new
      fetched = []
      provider.define_singleton_method(:cinemeta_series) { |id| { "imdb_id" => id, "url" => "https://www.imdb.com/title/#{id}/" } }
      provider.define_singleton_method(:wikidata) do |batch|
        batch.to_h do |entry|
          fetched << entry.catalog_imdb_id
          director = entry.catalog_imdb_id == "tt1234567" ? "Previous director" : "Current director"
          [entry.id, { "url" => "https://www.wikidata.org/wiki/Q42", "credits" => { "director" => [{ "name" => director }] } }]
        end
      end
      importer = CatalogMetadataImport.new(source, movies: provider)
      assert_equal 1, importer.refresh("series", limit: 1).fetch(:updated)
      assert_equal ["tt1234567"], fetched
      get media_collection_path(series)
      assert_response :success
      assert_select ".catalog-credits dd", text: "Previous director"

      catalog.publish_verified_match(series.reload, ImdbCatalog::Match.new("tt7654321", 8.2, {}))
      get media_collection_path(series)
      assert_response :success
      assert_select ".catalog-credits dd", text: "Previous director", count: 0
      assert_equal ["tt1234567"], fetched, "Reading must not cause a provider refresh"
      assert_equal 1, importer.refresh("series", limit: 1).fetch(:updated)
      get media_collection_path(series)
      assert_response :success
      assert_select ".catalog-credits dd", text: "Current director"
      assert_select ".catalog-credits dd", text: "Previous director", count: 0
      assert_equal ["tt1234567", "tt7654321"], fetched
      assert_equal 0, importer.refresh("series", limit: 1).fetch(:updated)
    end
  end

  test "film provider input is the actual lookup identity even without a unique IMDb response field" do
    with_source do |root, source|
      root.join("Faro (2020).mp4").write("video")
      LibraryScan.new(source).call
      film = MediaItem.in_source(source).sole
      catalog = ImdbCatalog.new(source)
      catalog.publish_verified_match(film, ImdbCatalog::Match.new("tt1234567", 7.1, {}))
      queries = []
      transport = Object.new
      transport.define_singleton_method(:get) do |url, **params|
        if (id = url[%r{/meta/movie/(tt[0-9]+)\.json}, 1])
          next { "meta" => { "id" => id } }
        end
        raise "Unexpected lookup" unless url == MovieCatalogMetadata::WIKIDATA
        id = params.fetch(:query)[/tt[0-9]+/]
        queries << id
        name = id == "tt1234567" ? "Former director" : "New director"
        rows = [id, "tt9999999"].map do |alias_id|
          { "localId" => film.id.to_s, "film" => "https://www.wikidata.org/entity/Q42", "imdb" => alias_id,
            "field" => "director", "value" => "https://www.wikidata.org/entity/Q43", "valueLabel" => name }
            .transform_values { |value| { "value" => value } }
        end
        { "results" => { "bindings" => rows } }
      end
      importer = CatalogMetadataImport.new(source, movies: MovieCatalogMetadata.new(transport))
      assert_equal 1, importer.refresh("films", limit: 1).fetch(:updated)
      get media_item_path(film)
      assert_response :success
      assert_select ".catalog-credits dd", text: "Former director"
      assert_nil film.reload.imported_metadata.dig("wikidata", "imdb_id")

      catalog.publish_verified_match(film.reload, ImdbCatalog::Match.new("tt7654321", 8.2, {}))
      get media_item_path(film)
      assert_response :success
      assert_select ".catalog-credits dd", text: "Former director", count: 0
      assert_equal "tt1234567", film.reload.catalog_metadata_snapshot.input_id("wikidata")
      assert_equal ["tt1234567"], queries
      assert_equal 1, importer.refresh("films", limit: 1).fetch(:updated)
      get media_item_path(film)
      assert_response :success
      assert_select ".catalog-credits dd", text: "New director"
      assert_select ".catalog-credits dd", text: "Former director", count: 0
      assert_equal "tt7654321", film.reload.catalog_metadata_snapshot.input_id("wikidata")
      assert_equal ["tt1234567", "tt7654321"], queries
      assert_equal 0, importer.refresh("films", limit: 1).fetch(:updated)
    end
  end

  test "lookup provenance distinguishes Cinemeta fallback, Wikipedia evidence and empty IMDb attempts" do
    with_source do |root, source|
      root.join("Faro (2020).mp4").write("video")
      root.join("Isla.mp4").write("video")
      root.join("Puerto (2021).mp4").write("video")
      LibraryScan.new(source).call
      items = MediaItem.in_source(source).index_by(&:title)
      fallback, wikipedia, empty = items.values_at("Faro", "Isla", "Puerto")
      wikipedia.update!(wikipedia_synopses: { "identity" => wikipedia.imdb_identity, "translations" => {
        "es" => { "language" => "es", "article" => "Isla (película)", "text" => "Sinopsis" }
      } })
      empty.update!(imdb_id: "tt7654321")
      calls = []
      transport = Object.new
      transport.define_singleton_method(:get) do |url, **params|
        calls << url
        case url
        when %r{/catalog/movie/top/search=}
          { "metas" => [{ "id" => "tt1234567", "name" => "Faro", "type" => "movie", "releaseInfo" => "2020" }] }
        when %r{/meta/movie/tt1234567}
          { "meta" => { "id" => "tt1234567", "genres" => ["Drama"] } }
        when %r{/meta/movie/tt7654321}
          { "meta" => {} }
        when "https://es.wikipedia.org/w/api.php"
          { "query" => { "pages" => [{ "title" => "Isla (película)", "pageprops" => { "wikibase_item" => "Q99" } }] } }
        when MovieCatalogMetadata::WIKIDATA
          query = params.fetch(:query)
          raise "Wrong input" unless query.include?("tt1234567") && query.include?("tt7654321") && query.include?("wd:Q99")
          rows = [[fallback, "Q42"], [wikipedia, "Q99"]].map do |entry, id|
            { "localId" => entry.id.to_s, "film" => "https://www.wikidata.org/entity/#{id}",
              "field" => "genre", "value" => "https://www.wikidata.org/entity/Q43", "valueLabel" => "Adventure" }
              .transform_values { |value| { "value" => value } }
          end
          { "results" => { "bindings" => rows } }
        else
          raise "Unexpected request: #{url}"
        end
      end
      importer = CatalogMetadataImport.new(source, movies: MovieCatalogMetadata.new(transport))
      assert_equal 2, importer.refresh("films").fetch(:updated)
      assert_nil fallback.reload.catalog_imdb_id, "Provider provenance is not a canonical match"
      assert_equal "tt1234567", fallback.catalog_metadata_snapshot.input_id("cinemeta")
      assert_equal "tt1234567", fallback.catalog_metadata_snapshot.input_id("wikidata")
      assert_includes fallback.catalog_genres, "Adventure"
      assert_nil wikipedia.reload.catalog_metadata_snapshot.input_id("wikidata")
      assert_includes wikipedia.catalog_genres, "Adventure"
      assert_equal "tt7654321", empty.reload.catalog_metadata_snapshot.input_id("cinemeta")
      assert_equal "tt7654321", empty.catalog_metadata_snapshot.input_id("wikidata")
      assert_empty empty.catalog_genres
      checked = calls.size
      assert_equal 0, importer.refresh("films").fetch(:updated)
      assert_equal checked, calls.size
    end
  end

  test "music and series also advance over pending entries under a limit" do
    with_source do |root, source|
      %w[Bruma Oleaje].each do |title|
        folder = root.join("Música", "Artista", title)
        folder.mkpath
        folder.join("01 Tema.flac").write("audio")
      end
      %w[Faro Costa].each_with_index do |title, index|
        folder = root.join("Series", title)
        folder.mkpath
        folder.join("S01E01.mp4").write("video")
        folder.join("tvshow.nfo").write("<tvshow><uniqueid type='imdb'>tt123456#{index}</uniqueid></tvshow>")
      end
      LibraryScan.new(source).call
      provider = Object.new
      provider.define_singleton_method(:album_groups) { |_, _| {} }
      provider.define_singleton_method(:details) { |_, _, group:| { "url" => "https://musicbrainz.org/" } }
      provider.define_singleton_method(:cinemeta_series) { |id| { "url" => "https://www.imdb.com/title/#{id}/", "imdb_id" => id } }
      provider.define_singleton_method(:wikidata) { |_| {} }
      importer = CatalogMetadataImport.new(source, music: provider, movies: provider)

      %w[music series].each do |kind|
        assert_equal 1, importer.refresh(kind, limit: 1).fetch(:updated)
        assert_equal 1, importer.refresh(kind, limit: 1).fetch(:updated)
        assert_equal 0, importer.refresh(kind, limit: 1).fetch(:updated)
      end
      assert_raises(ArgumentError) { importer.refresh("music", limit: 0) }
      assert_raises(ArgumentError) { importer.refresh("music", limit: 1, force: true) }
    end
  end

  test "daily public synopsis and verified source appear in actual detail without overriding explicit manual view" do
    with_source do |root, source|
      root.join("Faro (2020).mp4").write("video")
      LibraryScan.new(source).call
      film = MediaItem.in_source(source).find_by!(title: "Faro")
      film.create_imdb_title_match!(imdb_id: "tt1234567", media_identity: film.imdb_match_identity)
      film.reload
      progress = CatalogEnrichmentProgress.new(film)
      assert progress.record("wikipedia", { "url" => "https://es.wikipedia.org/wiki/Faro", "translations" => {
        "es" => { "text" => "Resumen de una obra pública", "language" => "es", "article" => "Faro" }
      } }, outcome: "found", input_id: "tt1234567")
      assert progress.record("wikidata", { "url" => "https://www.wikidata.org/wiki/Q123", "imdb_id" => "tt1234567", "credits" => { "director" => [{ "name" => "Ana López" }] } }, outcome: "found", input_id: "tt1234567")
      get media_item_path(film), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".detail-description", text: "Resumen de una obra pública"
      assert_select ".synopsis-source a[href=?]", "https://es.wikipedia.org/wiki/Faro"
      assert_select ".catalog-credit-sources a[href=?]", "https://www.wikidata.org/wiki/Q123"
      film.store_manual_metadata!({ "synopsis" => "Descripción manual" })
      get media_item_path(film), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".detail-description", text: "Descripción manual"
      assert_select ".detail-description", text: "Resumen de una obra pública", count: 0
    end
  end

  private

  def with_source
    previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir do |directory|
      ENV["MELOTRON_MEDIA_SOURCE"] = directory
      profile = Profile.create!(name: "Julia")
      post sign_in_path, params: { profile_id: profile.id }
      yield Pathname(directory), MediaSource.new
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = previous_source
  end
end
