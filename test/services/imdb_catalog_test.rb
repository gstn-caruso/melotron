require "test_helper"
require "tmpdir"
require "zlib"

class ImdbCatalogTest < ActiveSupport::TestCase
  setup do
    @folder = Pathname(Dir.mktmpdir("imdb-dataset-test"))
    @source = MediaSource.new(location: "/test/imdb-catalog")
    @film = item("Faro", kind: "movie", year: 2020, imdb_id: "tt1000001", genres: ["Local"], original_title: "Título NFO")
    @series = MediaCollection.create!(kind: "series", source_key: @source.key, relative_path: "series", category: "Series",
      title: "Estación", search_text: "estacion", scan_token: "test")
    @episode = item("Capítulo", kind: "episode", media_collection: @series, season: 1, episode: 2)
    @wrong = item("No es serie", kind: "movie", year: 2020, imdb_id: "tt1000002")
    @ambiguous = item("Ambigua", kind: "movie", year: 2021)
    @foreign = item("Faro", kind: "movie", year: 2020, source_key: "other")
    write_datasets
  end

  teardown do
    FileUtils.remove_entry(@folder)
  end

  test "persist metadata from the official rows without changing local facts or mixing episodes with series" do
    assert_equal 3, ImdbCatalog.new(@source).refresh(directory: @folder)
    film = @film.reload.official_imdb_match
    assert_equal "tt1000001", film.imdb_id
    assert_equal 7.8, film.rating
    assert_equal({ "primary_title" => "Faro", "original_title" => "Lighthouse", "start_year" => 2020, "runtime_minutes" => 95,
      "genres" => ["Drama", "Mystery"], "num_votes" => 1234 }, imdb_data(@film))
    assert_equal "Título NFO", @film.original_title
    assert_equal ["Local"], @film.genres
    assert_includes @film.catalog_genres, "Drama"
    assert_includes @film.catalog_genres, "Local"
    assert_equal ["Drama", "Mystery"], imdb_data(@film)["genres"]
    serie = @series.reload.official_imdb_match
    assert_equal "tt1000002", serie.imdb_id
    assert_equal 2022, imdb_data(@series)["end_year"]
    assert_equal 2020, imdb_data(@series)["start_year"]
    ep = @episode.reload.official_imdb_match
    assert_equal "tt1000003", ep.imdb_id
    assert_equal({ "primary_title" => "Arribo", "original_title" => "Arribo", "start_year" => 2020,
      "parent_imdb_id" => "tt1000002", "season_number" => 1, "episode_number" => 2, "num_votes" => 20 }, imdb_data(@episode))
    assert_nil imdb_data(@episode)["runtime_minutes"]
    assert_nil imdb_data(@episode)["genres"]
    assert_nil @wrong.reload.official_imdb_match
    assert_nil @ambiguous.reload.official_imdb_match
    assert_nil @foreign.reload.official_imdb_match
  end

  test "dry run and limited import do not clear existing matches; identical import does not write again" do
    catalog = ImdbCatalog.new(@source)
    assert_equal 3, catalog.refresh(directory: @folder, dry_run: true)
    assert_equal({ total: 3, matched: 1, ratings: 1, genres: 1, runtimes: 1, votes: 1 }, catalog.coverage.fetch("movie"))
    assert_equal({ total: 1, matched: 1, ratings: 1, genres: 0, runtimes: 0, votes: 1 }, catalog.coverage.fetch("episode"))
    assert_equal 0, ImdbTitleMatch.count
    assert_empty @film.reload.catalog_metadata
    assert_equal 1, ImdbCatalog.new(@source).refresh(directory: @folder, limit: 1)
    assert_equal 1, ImdbTitleMatch.count
    assert_equal 3, ImdbCatalog.new(@source).refresh(directory: @folder)
    previous = ImdbTitleMatch.order(:id).pluck(:id, :updated_at)
    snapshot = @film.reload.catalog_metadata.deep_dup
    travel 2.minutes do
      assert_equal 3, ImdbCatalog.new(@source).refresh(directory: @folder)
      assert_equal previous, ImdbTitleMatch.order(:id).pluck(:id, :updated_at)
      assert_equal 1, ImdbCatalog.new(@source).refresh(directory: @folder, limit: 1)
      assert_equal previous, ImdbTitleMatch.order(:id).pluck(:id, :updated_at)
      assert_equal snapshot, @film.reload.catalog_metadata
    end
  end

  test "metadata loses authority when local identity changes" do
    ImdbCatalog.new(@source).refresh(directory: @folder)
    @film.update!(title: "Otro título")
    assert_nil @film.official_imdb_match
    assert_equal ["Local"], @film.catalog_genres
  end

  test "the explicit episode ID must belong to the canonical parent and episode position" do
    wrong_episode = item("Capítulo duplicado", kind: "episode", media_collection: @series, season: 1, episode: 3, imdb_id: "tt1000003")
    assert_equal 3, ImdbCatalog.new(@source).refresh(directory: @folder)
    assert_nil wrong_episode.reload.official_imdb_match
  end

  test "invalid dataset structure cannot wipe existing valid matches" do
    ImdbCatalog.new(@source).refresh(directory: @folder)
    previous = ImdbTitleMatch.order(:id).pluck(:id, :rating)
    snapshot = @film.reload.catalog_metadata.deep_dup
    write(ImdbCatalog::RATINGS, ["invalid\theader", "tt1000001\t10"])
    assert_raises(ImdbCatalog::Unavailable) { ImdbCatalog.new(@source).refresh(directory: @folder) }
    assert_equal previous, ImdbTitleMatch.order(:id).pluck(:id, :rating)
    assert_equal snapshot, @film.reload.catalog_metadata
  end

  test "preserves other providers and a valid previous match when a later dataset lacks its row" do
    @film.record_catalog_metadata("cinemeta", { "url" => "https://example.test/film", "genres" => ["Adventure"] })
    @film.record_catalog_metadata("wikidata", { "url" => "https://www.wikidata.org/wiki/Q42", "tags" => ["Coastal"] })
    before = @film.reload.imported_metadata.deep_dup
    ImdbCatalog.new(@source).refresh(directory: @folder)
    assert_equal before, @film.reload.imported_metadata.slice("cinemeta", "wikidata")
    imdb_snapshot = @film.imported_metadata.fetch("imdb").deep_dup
    original_match = @film.official_imdb_match
    write(ImdbCatalog::BASICS, [ImdbCatalog::HEADERS.fetch(ImdbCatalog::BASICS).join("\t")])
    assert_equal 0, ImdbCatalog.new(@source).refresh(directory: @folder)
    assert_equal original_match.id, @film.reload.official_imdb_match.id
    assert_equal imdb_snapshot, @film.imported_metadata.fetch("imdb")
    assert_equal before, @film.imported_metadata.slice("cinemeta", "wikidata")
  end

  test "a changed episode position or parent identity invalidates its rating and metadata" do
    ImdbCatalog.new(@source).refresh(directory: @folder)
    assert @episode.reload.official_imdb_match
    @episode.update!(episode: 3)
    assert_nil @episode.official_imdb_match
    assert_empty @episode.imported_metadata
    @episode.update!(episode: 2)
    @series.update!(title: "Otra serie")
    @episode.reload
    assert_nil @episode.official_imdb_match
    assert_empty @episode.imported_metadata
  end

  test "legacy episode ratings and provider snapshots remain valid, new IMDb bindings invalidate selectively" do
    legacy_identity = [@episode.title, @episode.original_title, @episode.year, @episode.imdb_id].to_json
    legacy_catalog = [@episode.kind, @episode.title, @episode.original_title, @episode.artist, @episode.year, @episode.imdb_id]
    @episode.update_columns(catalog_metadata: { "identity" => legacy_catalog, "sources" => {
      "cinemeta" => { "genres" => ["Legacy"], "url" => "https://example.test/legacy" }
    } })
    legacy = @episode.create_imdb_title_match!(media_identity: legacy_identity, imdb_id: "tt1000003", rating: 8)
    @episode.film_sources.create!(media_identity: legacy_identity, provider: "rotten_tomatoes", origin: "wikidata",
      url: "https://www.rottentomatoes.com/tv/test/s01/e02", rating: 80)
    @episode.reload
    assert_equal legacy.id, @episode.official_imdb_match.id
    assert_equal 80, @episode.external_film_sources.fetch("rotten_tomatoes").rating
    assert_includes @episode.catalog_genres, "Legacy"
    ImdbCatalog.new(@source).refresh(directory: @folder)
    assert_equal legacy.id, @episode.reload.official_imdb_match.id
    assert_equal "tt1000003", @episode.imported_metadata.fetch("imdb").fetch("input_id")
    @episode.update!(episode: 3)
    assert_nil @episode.official_imdb_match
    assert_not @episode.imported_metadata.key?("imdb")
    assert_includes @episode.catalog_genres, "Legacy"
    assert_equal 80, @episode.external_film_sources.fetch("rotten_tomatoes").rating
  end

  test "oversized decompressed rows and files fail closed without changing existing matches" do
    ImdbCatalog.new(@source).refresh(directory: @folder)
    previous = ImdbTitleMatch.order(:id).pluck(:id, :rating)
    header = ImdbCatalog::HEADERS.fetch(ImdbCatalog::BASICS).join("\t")
    write(ImdbCatalog::BASICS, [header, "tt1000001\tmovie\t" + "x" * (ImdbCatalog::MAX_LINE_BYTES + 1)])
    assert_raises(ImdbCatalog::Unavailable) { ImdbCatalog.new(@source).refresh(directory: @folder) }
    assert_equal previous, ImdbTitleMatch.order(:id).pluck(:id, :rating)
    write_datasets
    stub_const(ImdbCatalog, :MAX_UNCOMPRESSED_BYTES, 100) do
      assert_raises(ImdbCatalog::Unavailable) { ImdbCatalog.new(@source).refresh(directory: @folder) }
    end
    assert_equal previous, ImdbTitleMatch.order(:id).pluck(:id, :rating)
  end

  test "an absent ratings row does not erase a valid existing rating or vote count" do
    ImdbCatalog.new(@source).refresh(directory: @folder)
    write(ImdbCatalog::RATINGS, [ImdbCatalog::HEADERS.fetch(ImdbCatalog::RATINGS).join("\t")])
    assert_equal 3, ImdbCatalog.new(@source).refresh(directory: @folder)
    assert_equal 7.8, @film.reload.imdb_score
    assert_equal 1234, @film.imported_metadata.fetch("imdb").fetch("num_votes")
  end

  test "a slow response still has a total deadline and no partial persistence" do
    response = Net::HTTPOK.new("1.1", "200", "OK")
    response.define_singleton_method(:read_body) do |&body|
      body.call("a")
      sleep 0.2
      body.call("b")
    end
    connection = Object.new
    connection.define_singleton_method(:request) { |_request, &block| block.call(response) }
    transport = Object.new
    transport.define_singleton_method(:start) { |*_args, **_options, &block| block.call(connection) }
    stub_const(ImdbCatalog, :MAX_DOWNLOAD_SECONDS, 0.03) do
      assert_raises(ImdbCatalog::Unavailable) { ImdbCatalog.new(@source, http: transport).refresh(limit: 1) }
    end
    assert_equal 0, ImdbTitleMatch.count
  end

  test "dry run reports ambiguous candidates and missing identifiers without deciding" do
    catalog = ImdbCatalog.new(@source)
    catalog.refresh(directory: @folder, dry_run: true)
    pending = catalog.pending.find { |entry| entry.fetch(:local_id) == @ambiguous.id && entry.fetch(:kind) == "movie" }

    assert_equal "ambiguous", pending.fetch(:reason)
    assert_equal %w[tt1000004 tt1000005], pending.fetch(:candidates).map { |row| row.fetch(:imdb_id) }
    assert_equal "Ambigua", pending.fetch(:candidates).first.fetch(:title)
    assert_equal 2021, pending.fetch(:candidates).first.fetch(:year)
    assert_equal 0, ImdbMatchDecision.count
    assert_equal 0, ImdbTitleMatch.count
  end

  test "rejecting a candidate does not turn a remaining ambiguous title into an automatic match" do
    review = ImdbMatchReview.new(@source)
    review.decide(directory: @folder, kind: "movie", local_id: @ambiguous.id, imdb_id: "tt1000004", action: "reject")
    ImdbCatalog.new(@source).refresh(directory: @folder)
    assert_nil @ambiguous.reload.official_imdb_match
    assert @ambiguous.imdb_candidate_rejected?("tt1000004")
    assert_equal 1, ImdbMatchDecision.count
  end

  test "manual confirmation is verified against the dataset and survives future imports" do
    review = ImdbMatchReview.new(@source)
    review.decide(directory: @folder, kind: "movie", local_id: @ambiguous.id, imdb_id: "tt1000005", action: "confirm")
    assert_equal "tt1000005", @ambiguous.reload.official_imdb_match.imdb_id
    assert_equal "tt1000005", @ambiguous.imdb_history_id
    assert_equal ["Drama"], @ambiguous.catalog_genres
    assert_equal "tt1000005", @ambiguous.manually_confirmed_imdb_id
    assert_equal 4, ImdbCatalog.new(@source).refresh(directory: @folder)
    assert_equal "tt1000005", @ambiguous.reload.official_imdb_match.imdb_id
    assert_equal 1, ImdbMatchDecision.count
    assert_equal 1, ImdbTitleMatch.where(media_item: @ambiguous).count

    assert_raises(ArgumentError) do
      review.decide(directory: @folder, kind: "movie", local_id: @ambiguous.id, imdb_id: "tt1000002", action: "confirm")
    end
    assert_equal "tt1000005", @ambiguous.reload.official_imdb_match.imdb_id
    @ambiguous.update!(title: "Otra identidad")
    assert_nil @ambiguous.manually_confirmed_imdb_id
    assert_nil @ambiguous.official_imdb_match
  end

  test "a corrected official series match invalidates provider data tied to the old input identity" do
    catalog = ImdbCatalog.new(@source)
    catalog.refresh(directory: @folder)
    assert_equal "tt1000002", @series.reload.catalog_imdb_id
    @series.record_catalog_metadata("wikidata", { "genres" => ["Comedy"], "credits" => { "director" => [{ "name" => "Wrong director" }] } }, input_id: "tt1000002")
    assert_includes @series.reload.catalog_genres, "Comedy"

    rows = Zlib::GzipReader.open(@folder.join(ImdbCatalog::BASICS), &:read).lines.map(&:chomp)
    rows.map! { |row| row.start_with?("tt1000002\t") ? row.sub("tt1000002", "tt1000006") : row }
    write(ImdbCatalog::BASICS, rows)
    catalog.refresh(directory: @folder)
    assert_equal "tt1000006", @series.reload.catalog_imdb_id
    assert_nil @series.manually_confirmed_imdb_id
    assert_not @series.catalog_provider_identity_matches?("wikidata")
    assert_not_includes @series.catalog_genres, "Comedy"
    assert_empty @series.catalog_details.dig(:credits, "director")
    assert_equal "tt1000002", @series.catalog_metadata_snapshot.input_id("wikidata")
  end

  test "manual confirmation governs provider request and response without relinking the local title" do
    @film.record_catalog_metadata("wikidata", { "genres" => ["Adventure"] }, input_id: "tt1000001")
    review = ImdbMatchReview.new(@source)
    review.decide(directory: @folder, kind: "movie", local_id: @film.id, imdb_id: "tt1000005", action: "confirm")
    @film.reload
    assert_equal "tt1000001", @film.local_imdb_id
    assert_equal "tt1000005", @film.catalog_imdb_id
    assert_not_includes @film.catalog_genres, "Adventure"

    provider = Object.new
    def provider.get(url)
      raise "Unexpected identity: #{url}" unless url.end_with?("/meta/movie/tt1000005.json")

      { "meta" => { "id" => "tt1000005", "genres" => ["Comedy"] } }
    end
    data = MovieCatalogMetadata.new(provider).cinemeta(@film)
    assert_equal "tt1000005", data["imdb_id"]
    @film.record_catalog_metadata("cinemeta", data, input_id: "tt1000001")
    assert_not @film.reload.catalog_provider_identity_matches?("cinemeta"), "Conflicting input and response IDs are not evidence"
    @film.record_catalog_metadata("cinemeta", data, input_id: "tt1000005")
    assert_includes @film.reload.catalog_genres, "Comedy"
    @film.record_catalog_metadata("wikidata", { "genres" => ["Romance"] })
    assert_not_includes @film.reload.catalog_genres, "Romance"
    @film.record_catalog_metadata("wikidata", { "genres" => ["Romance"] }, input_id: "tt1000005")
    assert_includes @film.reload.catalog_genres, "Romance"
  end

  test "manual series confirmation enables reliable episode binding without writing the NFO" do
    @series.update!(title: "Alias indistinto")
    review = ImdbMatchReview.new(@source)
    review.decide(directory: @folder, kind: "series", local_id: @series.id, imdb_id: "tt1000002", action: "confirm")
    ImdbCatalog.new(@source).refresh(directory: @folder)
    assert_equal "tt1000002", @series.reload.official_imdb_match.imdb_id
    assert_equal "tt1000003", @episode.reload.official_imdb_match.imdb_id
    assert_equal "Alias indistinto", @series.title
    assert_nil @series.imdb_id
  end

  test "manual replacement of series identity invalidates previously bound episodes until reimport" do
    ImdbCatalog.new(@source).refresh(directory: @folder)
    assert @episode.reload.official_imdb_match
    # Add another verified series and its matching episode, keeping the previous dataset rows.
    rows = Zlib::GzipReader.open(@folder.join(ImdbCatalog::BASICS), &:read).lines.map(&:chomp)
    rows << ["tt1000006", "tvSeries", "Estación", "Station II", "0", "2020", "2022", "45", "Drama"].join("\t")
    rows << ["tt1000007", "tvEpisode", "Arribo II", "Arribo II", "0", "2020", "\\N", "45", "Drama"].join("\t")
    write(ImdbCatalog::BASICS, rows)
    relations = Zlib::GzipReader.open(@folder.join(ImdbCatalog::EPISODES), &:read).lines.map(&:chomp)
    relations << "tt1000007\ttt1000006\t1\t2"
    write(ImdbCatalog::EPISODES, relations)
    ImdbMatchReview.new(@source).decide(directory: @folder, kind: "series", local_id: @series.id, imdb_id: "tt1000006", action: "confirm")
    @episode.update!(imdb_rating: 9.7)
    assert_nil @episode.reload.official_imdb_match
    assert_nil @episode.imdb_score
    assert_not @episode.imported_metadata.key?("imdb")
    ImdbCatalog.new(@source).refresh(directory: @folder)
    assert_equal "tt1000007", @episode.reload.official_imdb_match.imdb_id
  end

  test "a confirmed title without a rating never inherits a conflicting local rating" do
    @film.update!(imdb_rating: 9.8)
    review = ImdbMatchReview.new(@source)
    review.decide(directory: @folder, kind: "movie", local_id: @film.id, imdb_id: "tt1000005", action: "confirm")
    assert_nil @film.reload.imdb_score
    assert_empty CatalogScores.for([@film], "imdb")
    assert_equal 9.8, @film.imdb_rating
    ratings = Zlib::GzipReader.open(@folder.join(ImdbCatalog::RATINGS), &:read).lines.map(&:chomp)
    ratings << "tt1000005\t6.2\t100"
    write(ImdbCatalog::RATINGS, ratings)
    ImdbCatalog.new(@source).refresh(directory: @folder)
    assert_equal 6.2, @film.reload.imdb_score
  end

  test "rejecting a known provider IMDb ID excludes its metadata and prevents fetching it again" do
    data = { "imdb_id" => "tt1000004", "url" => "https://www.imdb.com/title/tt1000004/", "genres" => ["Drama"] }
    @ambiguous.record_catalog_metadata("cinemeta", data)
    @ambiguous.record_catalog_metadata("wikidata", data)
    ImdbMatchReview.new(@source).decide(directory: @folder, kind: "movie", local_id: @ambiguous.id, imdb_id: "tt1000004", action: "reject")
    assert_empty @ambiguous.reload.imported_metadata
    provider = Object.new
    def provider.get(url)
      raise "Rejected identity was fetched" if url.include?("/meta/movie/tt1000004")

      { "metas" => [{ "id" => "tt1000004", "name" => "Ambigua", "type" => "movie", "releaseInfo" => "2021" }] }
    end
    assert_empty MovieCatalogMetadata.new(provider).cinemeta(@ambiguous)
    @ambiguous.record_catalog_metadata("wikidata", { "url" => "https://www.wikidata.org/wiki/Q1", "genres" => ["Drama"] })
    assert_equal ["Drama"], @ambiguous.reload.catalog_genres
  end

  test "rejecting an ID changes the remote poster cache key and prevents heuristic requests" do
    @ambiguous.update!(imdb_id: "tt1000004")
    previous_cache = CommercialPosters.destination(@ambiguous)
    review = ImdbMatchReview.new(@source)
    review.decide(directory: @folder, kind: "movie", local_id: @ambiguous.id, imdb_id: "tt1000004", action: "reject")
    assert_not_equal previous_cache, CommercialPosters.destination(@ambiguous.reload)
    assert_nil @ambiguous.catalog_imdb_id
    @ambiguous.record_catalog_metadata("wikidata", { "imdb_id" => "tt1000005", "genres" => ["Romance"] })
    assert_not @ambiguous.reload.catalog_provider_identity_matches?("wikidata")
    assert_not_includes @ambiguous.catalog_genres, "Romance"
    importer = CommercialPosters.new(@source)
    def importer.get(*)
      raise "Rejected or heuristic identity requested"
    end
    MediaItem.in_source(@source).where.not(id: @ambiguous.id).update_all(available: false)
    @series.update!(available: false)
    assert_equal 0, importer.import
  end

  private

  def imdb_data(entry)
    data = entry.reload.catalog_metadata_snapshot.content("imdb")
    assert_equal entry.official_imdb_match.imdb_id, data.fetch("input_id")
    assert_equal entry.imdb_match_identity, data.fetch("match_identity")
    assert_equal "https://www.imdb.com/title/#{entry.official_imdb_match.imdb_id}/", data.fetch("url")
    data.except("input_id", "url", "match_identity")
  end

  def item(title, **attrs)
    MediaItem.create!({ source_key: @source.key, relative_path: "#{title}.mp4", kind: "movie", category: "Videos",
      title: title, search_text: title.downcase, scan_token: "test", byte_size: 1, file_modified_at: Time.current }.merge(attrs))
  end

  def write_datasets
    write(ImdbCatalog::BASICS, [
      "tconst\ttitleType\tprimaryTitle\toriginalTitle\tisAdult\tstartYear\tendYear\truntimeMinutes\tgenres",
      "tt1000001\tmovie\tFaro\tLighthouse\t0\t2020\t\\N\t95\tDrama,Mystery",
      "tt1000002\ttvSeries\tEstación\tStation\t0\t2020\t2022\t45\tSci-Fi",
      "tt1000003\ttvEpisode\tArribo\tArribo\t0\t2020\t\\N\t\\N\t\\N",
      "tt1000004\tmovie\tAmbigua\tAmbigua\t0\t2021\t\\N\t90\tDrama",
      "tt1000005\tmovie\tAmbigua\tAmbigua\t0\t2021\t\\N\t90\tDrama"
    ])
    write(ImdbCatalog::RATINGS, ["tconst\taverageRating\tnumVotes", "tt1000001\t7.8\t1234", "tt1000002\t8.2\t100", "tt1000003\t8.5\t20"])
    write(ImdbCatalog::EPISODES, ["tconst\tparentTconst\tseasonNumber\tepisodeNumber", "tt1000003\ttt1000002\t1\t2"])
  end

  def write(file, rows)
    Zlib::GzipWriter.open(@folder.join(file)) { |out| out.puts(rows) }
  end
end
