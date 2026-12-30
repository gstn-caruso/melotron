require "test_helper"
require "tmpdir"
require "zlib"

class CatalogScoresTest < ActionDispatch::IntegrationTest
  test "orders IMDb, Rotten Tomatoes and both averages while keeping unrated titles last" do
    source = MediaSource.new
    profile = Profile.create!(name: "Ana")
    alpha = create_movie(source, "Alfa", 8.8)
    beta = create_movie(source, "Beta", 8.4)
    charlie = create_movie(source, "Charlie", 6.0)
    delta = create_movie(source, "Delta", nil)
    echo = create_movie(source, "Eco", nil)
    alpha.create_imdb_title_match!(imdb_id: "tt1234567", media_identity: alpha.imdb_identity, rating: 9.1)
    delta.create_imdb_title_match!(imdb_id: "tt1234568", media_identity: "stale", rating: 10)
    add_tomatometer(alpha, 32)
    add_tomatometer(beta, 95)
    add_tomatometer(echo, 0)
    add_tomatometer(delta, 100, media_identity: "stale")
    alpha.media_ratings.create!(profile: profile, rating: 2)
    charlie.media_ratings.create!(profile: profile, rating: 4.5)
    charlie.media_ratings.create!(profile: Profile.create!(name: "Luz"), rating: 4)
    post sign_in_path, params: { profile_id: profile.id }

    get browse_path, params: { tipo: "movies", orden: "imdb" }
    assert_equal %w[Alfa Beta Charlie Delta Eco], movie_titles
    assert_select ".media-poster .card-score", count: 0

    get browse_path, params: { tipo: "movies", orden: "rotten_tomatoes" }
    assert_equal %w[Beta Alfa Eco Charlie Delta], movie_titles

    get catalog_search_path, params: { tipo: "movies", orden: "average", categoria: "Películas", q: "catálogo" }
    assert_equal %w[Beta Alfa Charlie Eco Delta], movie_titles
    assert_select "select#browse-sort option[selected][value=average]", text: "Popularidad"
    sort_form = css_select("form.catalog-native-filter[action='/buscar']").find { |form| form.at_css("select#browse-sort") }
    assert_equal "movies", sort_form.at_css("input[name=tipo]")["value"]
    assert_equal "Películas", sort_form.at_css("input[name=categoria]")["value"]
    assert_equal "catálogo", sort_form.at_css("input[name=q]")["value"]
    assert sort_form.at_css("option[value=profiles]")

    get catalog_search_path, params: { q: "catálogo", orden: "profiles" }
    assert_equal %w[Charlie Alfa Beta Delta Eco], movie_titles
  end

  test "imports separate IMDb scores for a series and its episodes and a series Tomatometer" do
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("melotron-series-scores") do |directory|
      ENV["MELOTRON_MEDIA_SOURCE"] = directory
      root = Pathname(directory)
      show = root.join("Series/Órbita (2021)")
      show.mkpath
      show.join("tvshow.nfo").write('<tvshow><ratings><rating name="imdb"><value>7.5</value></rating></ratings></tvshow>')
      show.join("S01E02 - Despegue.mp4").binwrite("video")
      %w[Estación Antigua].each do |title|
        folder = root.join("Series", title)
        folder.mkpath
        folder.join("S01E01.mp4").binwrite("video")
      end
      LibraryScan.new.call

      write_dataset(root, ImdbCatalog::BASICS, [
        "tconst\ttitleType\tprimaryTitle\toriginalTitle\tisAdult\tstartYear\tendYear\truntimeMinutes\tgenres",
        "tt1234567\tmovie\tÓrbita\tÓrbita\t0\t2021\t\\N\t90\tDrama",
        "tt1234568\ttvSeries\tÓrbita\tÓrbita\t0\t2021\t2023\t45\tDrama",
        "tt1234570\ttvSeries\tEstación\tEstación\t0\t2020\t\\N\t45\tDrama",
        "tt1234571\ttvSeries\tAntigua\tAntigua\t0\t2018\t\\N\t45\tDrama",
        "tt1234572\ttvSeries\tAntigua\tAntigua\t0\t2025\t\\N\t45\tDrama"
      ])
      write_dataset(root, ImdbCatalog::EPISODES, ["tconst\tparentTconst\tseasonNumber\tepisodeNumber", "tt1234569\ttt1234568\t1\t2"])
      write_dataset(root, ImdbCatalog::RATINGS, ["tconst\taverageRating\tnumVotes", "tt1234568\t8.1\t100", "tt1234569\t9.3\t250"])
      assert_equal 3, ImdbCatalog.new.refresh(directory: root)

      series_scope = MediaCollection.in_source(MediaSource.new)
      assert_equal "tt1234570", series_scope.find_by!(title: "Estación").official_imdb_match.imdb_id
      assert_nil series_scope.find_by!(title: "Antigua").official_imdb_match
      series = series_scope.find_by!(title: "Órbita")
      episode = series.media_items.sole
      assert_equal 7.5, series.imdb_rating
      assert_equal [8.1, 9.3], [series.imdb_score, episode.imdb_score]
      importer = WikidataFilmSources.new
      importer.define_singleton_method(:query) do |sparql|
        next [] unless sparql.include?("tt1234568")

        entity = "https://www.wikidata.org/entity/"
        [{ "localId" => series.id.to_s, "film" => "#{entity}Q123", "rottenTomatoes" => "tv/orbita",
          "provider" => "#{entity}Q105584", "method" => "#{entity}Q108403393", "score" => "97%", "date" => "2021-05-01T00:00:00Z" }]
      end
      assert_equal 1, importer.refresh
      profile = Profile.create!(name: "Ana")
      post sign_in_path, params: { profile_id: profile.id }
      get browse_path, params: { tipo: "series", orden: "average" }
      assert_select ".media-series .card-score", count: 0
      get catalog_search_path, params: { q: "Despegue", orden: "imdb" }
      assert_select ".media-episode .card-score", text: "IMDb 9,3/10"
      get media_collection_path(series)
      assert_equal 97, series.reload.external_film_sources.fetch("rotten_tomatoes").rating
      assert_select ".screen-score strong", text: "8,1/10"
      assert_select '.tomatometer-score[href="https://www.rottentomatoes.com/tv/orbita"][aria-label="Rotten Tomatoes: 97%"]' do
        assert_select 'svg.tomatometer-icon[aria-hidden=true]', count: 1
        assert_select "strong", text: "97%"
      end
      assert_select ".screen-external-scores time[datetime='2021-05-01']", count: 0
      assert_select "a[href=\"https://www.wikidata.org/wiki/Q123\"]", text: "Ver datos registrados en Wikidata", count: 1
      assert_select "footer.catalog-footer .catalog-footer-wikidata a", count: 1
      assert_equal Date.new(2021, 5, 1), series.reload.external_film_sources.fetch("rotten_tomatoes").rating_date
      assert_select ".film-links, .imdb-episode-ratings", count: 0
      assert_select ".episode-imdb-score", text: "IMDb 9,3/10"
      get media_item_path(episode)
      assert_select ".screen-score strong", text: "9,3/10"
      assert_select ".tomatometer-score", count: 0
      assert_select "a[href='https://www.imdb.com/title/tt1234569/']", count: 0
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
  end

  private

  def create_movie(source, title, rating)
    MediaItem.create!(source_key: source.key, relative_path: "#{title}.mp4", kind: "movie", category: "Películas",
      title: title, search_text: "#{MediaText.normalize(title)} catalogo", scan_token: "test", byte_size: 1,
      file_modified_at: Time.current, imdb_rating: rating)
  end

  def add_tomatometer(title, rating, media_identity: title.imdb_identity)
    title.film_sources.create!(provider: "rotten_tomatoes", origin: "wikidata", url: "https://www.rottentomatoes.com/m/title",
      rating: rating, media_identity: media_identity)
  end

  def movie_titles
    css_select(".media-movie .card-title").map(&:text)
  end

  def write_dataset(directory, filename, rows)
    Zlib::GzipWriter.open(directory.join(filename)) { |file| file.puts(rows) }
  end
end
