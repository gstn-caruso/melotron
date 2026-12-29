require "test_helper"
require "tmpdir"
require "zlib"

class ImdbMetadataTest < ActionDispatch::IntegrationTest
  test "confirmed ambiguous title presents the chosen facts and current rating without using the old poster cache" do
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("imdb-review-ui") do |path|
      ENV["MELOTRON_MEDIA_SOURCE"] = path
      root = Pathname(path)
      root.join("Faro (2020).mp4").write("video")
      LibraryScan.new.call
      film = MediaItem.in_source(MediaSource.new).sole
      old_poster = CommercialPosters.destination(film)
      Zlib::GzipWriter.open(root.join(ImdbCatalog::BASICS)) do |file|
        file.puts(ImdbCatalog::HEADERS.fetch(ImdbCatalog::BASICS).join("\t"))
        file.puts(["tt1000001", "movie", "Faro", "Faro de prueba A", "0", "2020", "\\N", "95", "Drama"].join("\t"))
        file.puts(["tt1000002", "movie", "Faro", "Faro de prueba B", "0", "2020", "\\N", "110", "Comedy"].join("\t"))
      end
      Zlib::GzipWriter.open(root.join(ImdbCatalog::RATINGS)) do |file|
        file.puts(ImdbCatalog::HEADERS.fetch(ImdbCatalog::RATINGS).join("\t"))
        file.puts("tt1000001\t7.8\t1234", "tt1000002\t8.2\t1400")
      end
      film.update!(wikipedia_synopses: { identity: film.imdb_identity, imdb_id: "tt1000001", translations: {
        es: { text: "Argumento de otra película", language: "es", article: "Faro A" }
      } })
      film.record_catalog_metadata("wikidata", { "url" => "https://www.wikidata.org/wiki/Q1", "credits" => {
        "director" => [{ "name" => "Director anterior" }]
      } })
      film.film_sources.create!(media_identity: film.imdb_identity, provider: "rotten_tomatoes", origin: "wikidata",
        url: "https://www.rottentomatoes.com/m/old", rating: 90)
      assert_equal 0, ImdbCatalog.new.refresh(directory: root)
      ImdbMatchReview.new.decide(directory: root, kind: "movie", local_id: film.id, imdb_id: "tt1000002", action: "confirm")
      assert_not_equal old_poster, CommercialPosters.destination(film.reload)
      assert_equal 1, film.film_sources.count
      assert_empty film.external_film_sources
      assert_not film.imported_metadata.key?("wikidata")
      provider = Object.new
      provider.define_singleton_method(:wikidata) { |batch| batch.to_h { |entry| [entry.id, { "input_id" => entry.catalog_imdb_id, "url" => "https://www.wikidata.org/wiki/Q2", "genres" => ["Comedy"] }] } }
      provider.define_singleton_method(:cinemeta) { |entry| { "input_id" => entry.catalog_imdb_id } }
      import = CatalogMetadataImport.new(MediaSource.new, movies: provider)
      assert_equal 1, import.refresh("films").fetch(:updated)
      assert_equal 0, import.refresh("films").fetch(:updated)
      assert_equal "tt1000002", film.reload.imported_metadata.dig("wikidata", "input_id")
      assert_equal 0, ImdbCurrentRatingsImport.new.refresh(directory: root)
      assert_empty ImdbRatingObservation.all
      profile = Profile.create!(name: "Revisión IMDb")
      post sign_in_path, params: { profile_id: profile.id }

      get media_item_path(film), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".movie-information .catalog-credits dd", text: "Faro de prueba B"
      assert_select ".movie-information .catalog-credits dd", text: "1 h 50 min"
      assert_select ".movie-information .catalog-credits dd", text: "Faro de prueba A", count: 0
      assert_select ".detail-description", text: "Argumento de otra película", count: 0
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
  end

  test "shows verified data and votes on film details, and uses IMDb genres in existing browsing" do
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("imdb-ui") do |path|
      ENV["MELOTRON_MEDIA_SOURCE"] = path
      root = Pathname(path)
      root.join("Faro (2020).mp4").write("video")
      root.join("Puerto (2020).mp4").write("video")
      LibraryScan.new.call
      film = MediaItem.in_source(MediaSource.new).find_by!(title: "Faro")
      Zlib::GzipWriter.open(root.join(ImdbCatalog::BASICS)) do |file|
        file.puts(ImdbCatalog::HEADERS.fetch(ImdbCatalog::BASICS).join("\t"))
        file.puts(["tt1000001", "movie", "Faro", "Lighthouse", "0", "2020", "\\N", "95", "Drama,Mystery"].join("\t"))
      end
      Zlib::GzipWriter.open(root.join(ImdbCatalog::RATINGS)) do |file|
        file.puts(ImdbCatalog::HEADERS.fetch(ImdbCatalog::RATINGS).join("\t"))
        file.puts("tt1000001\t7.8\t1234")
      end
      assert_equal 1, ImdbCatalog.new.refresh(directory: root)
      profile = Profile.create!(name: "Ana IMDb")
      post sign_in_path, params: { profile_id: profile.id }

      get media_item_path(film), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".movie-information #catalog-details-title", count: 0
      assert_select ".movie-information .catalog-credits dd", text: "Lighthouse"
      assert_select ".movie-information .catalog-credits dd", text: "1 h 35 min"
      assert_select ".movie-information .catalog-credits dd", text: "Drama · Mystery"
      assert_select ".film-score .imdb-votes", text: /1[.,]234 votos/
      assert_select ".catalog-footer-imdb", text: /Information courtesy of IMDb/
      assert_select ".movie-information .catalog-credit-sources", count: 0

      get browse_path, params: { tipo: "movies", categoria: "Drama" }, headers: { "Accept-Language" => "es" }
      assert_select ".media-movie .card-title", text: "Faro"
      assert_select ".media-movie .card-title", text: "Puerto", count: 0
      assert_select ".catalog-footer-imdb", text: /Information courtesy of IMDb/

      film.update!(title: "Faro corregido")
      get media_item_path(film)
      assert_select ".movie-information .catalog-credits dd", text: "Lighthouse", count: 0
      assert_select ".imdb-votes", count: 0
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
  end
end
