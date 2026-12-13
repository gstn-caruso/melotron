require "test_helper"
require "tmpdir"

class CatalogRecommendationsTest < ActionDispatch::IntegrationTest
  test "recommends unseen titles by section and profile and refreshes them after three days" do
    with_source do
      profile = Profile.create!(name: "Ana")
      other = Profile.create!(name: "Luna")
      film = add_item("Marea", kind: "movie", tags: ["Órbita"], genres: ["Drama"])
      play(profile, film)
      other_watched = add_item("Mirador", kind: "movie", tags: ["Montaña"])
      play(other, other_watched)
      play(profile, add_item("Montaje", kind: "movie", tags: ["Desierto"]), at: 2.days.ago)
      exact = add_item("Órbita lejana", kind: "movie", tags: ["orbita"])
      add_item("A la deriva", kind: "movie", tags: ["Desierto"])
      11.times { |index| add_item("Drama #{index}", kind: "movie", genres: ["Drama"]) }
      new_history = add_item("Aventura alpina", kind: "movie", tags: ["Montaña"])
      add_item("Afuera", kind: "movie", tags: ["Órbita"], available: false)
      add_item("Ajena", kind: "movie", tags: ["Órbita"], source_key: "other-source")

      series = add_collection("Horizonte", kind: "series")
      series.update!(imdb_id: "tt1234567")
      add_item("Piloto", kind: "episode", collection: series)
      watched_series = add_collection("Primera órbita", kind: "series")
      watched_series.update!(imdb_id: "tt1234568")
      play(profile, add_item("Primer capítulo", kind: "episode", collection: watched_series))
      client = Object.new
      client.define_singleton_method(:get) do |url|
        id = url[%r{/meta/series/(tt\d+)\.json\z}, 1]
        raise "Unexpected metadata request for #{url}" unless id

        { "meta" => { "id" => id, "genres" => ["Science Fiction"] } }
      end
      metadata_import = CatalogMetadataImport.new(@source, movies: MovieCatalogMetadata.new(client))
      assert_equal 2, metadata_import.refresh("series").fetch(:updated)
      assert_equal ["Science Fiction"], series.reload.catalog_genres
      add_item("Documental orbital", kind: "video", tags: ["Órbita"])

      listened = add_collection("Anoche", kind: "album")
      play(profile, add_item("Un tema", kind: "track", collection: listened, tags: ["JazZ Fusión"]))
      album = add_collection("Improvisaciones", kind: "album")
      add_item("Otro tema", kind: "track", collection: album, tags: ["Jazz-fusion"])
      add_item("Apertura", kind: "video", category: "Recitales", path: "Recitales/Noche de jazz/01 Apertura.mp4", tags: ["Jazz Fusión"])
      add_item("Cierre", kind: "video", category: "Recitales", path: "Recitales/Noche de jazz/02 Cierre.mp4", tags: ["Jazz Fusión"])

      post sign_in_path, params: { profile_id: profile.id }
      assert_enqueued_with(job: RefreshCatalogRecommendationsJob) { get browse_path(tipo: "movies") }
      generated_at = Time.utc(2026, 12, 30, 12)
      travel_to(generated_at) { perform_enqueued_jobs(only: RefreshCatalogRecommendationsJob) }

      get browse_path(tipo: "movies")
      assert_select "[data-browse-favorites] + section[data-browse-recommendations=movies]" do
        assert_select "h2", text: "Recomendados"
      end
      titles = css_select("[data-browse-recommendations=movies] .card-title").map(&:text)
      assert_equal 10, titles.size
      assert_equal [exact.title, "A la deriva"], titles.first(2)
      assert_empty titles & [film.title, "Aventura alpina", "Afuera", "Ajena"]

      { "series" => series.title, "music" => album.title, "concerts" => "Noche de jazz", "videos" => "Documental orbital" }.each do |tab, title|
        get browse_path(tipo: tab)
        assert_select "[data-browse-recommendations=?] .card-title", tab, count: 1, text: title
      end
      get browse_path(tipo: "music")
      assert_select "[data-browse-recommendations] a[href=?]", media_collection_path(album)

      post sign_in_path, params: { profile_id: other.id }
      get browse_path(tipo: "movies")
      assert_select "[data-browse-recommendations] .card-title", count: 1, text: "Aventura alpina"
      exact.update!(available: false)
      post sign_in_path, params: { profile_id: profile.id }
      get browse_path(tipo: "movies")
      assert_select "[data-browse-recommendations] .card-title", count: 0, text: exact.title
      snapshot = profile.catalog_recommendations.sole
      initial_selections = snapshot.selections

      travel_to(generated_at + 3.days - 1.second) do
        play(profile, new_history)
        RefreshCatalogRecommendationsJob.perform_now
      end
      assert_equal generated_at, snapshot.reload.generated_at
      assert_equal initial_selections, snapshot.selections

      travel_to(generated_at + 3.days) { RefreshCatalogRecommendationsJob.perform_now }
      assert_equal generated_at + 3.days, snapshot.reload.generated_at
      assert_equal ["item", other_watched.id], snapshot.selections.fetch("movies").first
    end
  end

  private

  def with_source
    Dir.mktmpdir do |root|
      previous = ENV["MELOTRON_MEDIA_SOURCE"]
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      @source = MediaSource.new
      yield
    ensure
      ENV["MELOTRON_MEDIA_SOURCE"] = previous
    end
  end

  def add_collection(title, kind:)
    MediaCollection.create!(title: title, kind: kind, relative_path: title, scan_token: "test",
      search_text: MediaText.normalize(title), source_key: @source.key, category: kind)
  end

  def add_item(title, kind:, tags: [], genres: [], collection: nil, category: kind, path: "#{title}.mp4",
      available: true, source_key: @source.key)
    MediaItem.create!(title: title, kind: kind, category: category, relative_path: path, media_collection: collection,
      genres: genres, nfo_metadata: { "tags" => tags }, source_key: source_key, available: available,
      search_text: MediaText.normalize(title), scan_token: "test", byte_size: 1, file_modified_at: Time.current)
  end

  def play(profile, item, at: Time.current)
    profile.media_activities.create!(media_item: item, played_at: at, position: 60, duration: 60, completed: true)
  end
end
