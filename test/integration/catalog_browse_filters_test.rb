require "test_helper"
require "tmpdir"

class CatalogBrowseFiltersTest < ActionDispatch::IntegrationTest
  test "search, folder and tab filters preserve the active navigation and valid ordering" do
    previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("browse-filters") do |directory|
      ENV["MELOTRON_MEDIA_SOURCE"] = directory
      root = Pathname(directory)
      [
        "Películas/Órbita (2024).mp4",
        "Películas/Bruma (1999).mp4",
        "Documental/Órbita exterior.mp4",
        "Charlas/Encuentro.mp4",
        "Series/Órbita/S01E01.mp4",
        "Música/Artista/Álbum (2020)/01 Tema.flac",
        "Recitales/Artista - En vivo (2009).mp4"
      ].each do |relative|
        path = root.join(relative)
        path.dirname.mkpath
        path.write("synthetic")
      end
      LibraryScan.new.call
      source = MediaSource.new
      MediaItem.in_source(source).find_by!(kind: "movie", title: "Órbita").update!(genres: ["Drama"])
      MediaItem.in_source(source).find_by!(kind: "movie", title: "Bruma").update!(genres: ["Comedy"])
      post sign_in_path, params: { profile_id: Profile.create!(name: "Filters").id }
      headers = { "Accept-Language" => "es" }

      get browse_path(q: "  orbita  ", tipo: "movies", carpeta: "Películas"), headers: headers
      assert_redirected_to catalog_search_path(q: "  orbita  ", tipo: "movies", carpeta: "Películas")
      follow_redirect!
      assert_response :success
      assert_select "input#catalog-search[value=orbita]"
      assert_equal ["Órbita"], css_select(".media-grid .card-title").map(&:text)
      assert_select '.main-nav a[aria-current="page"]', count: 1

      get browse_path(tipo: "movies", categoria: " drama ", orden: "invalid"), headers: headers
      assert_response :success
      assert_select '.catalog-filter-row select#browse-sort option[selected][value=""]', text: "Título"
      assert_select ".catalog-filter-row label[for=browse-sort]", text: "Ordenar por", count: 1
      assert_select "header.topbar nav.main-nav", count: 1
      assert_select ".catalog-filter-row", count: 1
      assert_select "details.cinema-filter", count: 0
      assert_select ".catalog-filter-row > form select[data-catalog-filter]", count: 2
      assert_equal ["Órbita"], css_select(".media-grid .card-title").map(&:text)
      assert_select 'form[action=?]', browse_path do |forms|
        form = forms.find { |candidate| candidate.at_css("select#browse-sort") }
        assert_equal "Drama", form.at_css("input[name=categoria]")["value"]
        assert_equal "movies", form.at_css("input[name=tipo]")["value"]
      end

      get browse_path(tipo: "movies", categoria: "Drama", orden: "year", vista: "all"), headers: headers
      forms = css_select("form.catalog-native-filter")
      assert_equal "all", forms.find { |form| form.at_css("select#browse-genre") }.at_css("input[name=vista]")["value"]
      assert_equal "year", forms.find { |form| form.at_css("select#browse-genre") }.at_css("input[name=orden]")["value"]
      assert_equal "Drama", forms.find { |form| form.at_css("select#browse-sort") }.at_css("input[name=categoria]")["value"]
      assert_select ".catalog-filter-row select#browse-sort option[selected][value=year]"
      get media_item_path(MediaItem.in_source(source).find_by!(title: "Órbita", kind: "movie"))
      assert_response :success
      assert_select ".catalog-filter-row", count: 0
      assert_select "header.topbar nav.main-nav:not(.glass-surface)", count: 1

      get browse_path(tipo: "movies", categoria: "unknown"), headers: headers
      assert_select 'select#browse-genre option[selected][value=""]'
      assert_equal ["Bruma", "Órbita"], css_select(".media-grid .card-title").map(&:text)

      get browse_path(tipo: "videos", categoria: "Charlas"), headers: headers
      assert_equal ["Encuentro"], css_select(".media-grid .card-title").map(&:text)
      assert_select "select#browse-sort option", text: "Año"
      assert_select "select#browse-sort option", text: /IMDb/, count: 0

      get browse_path(tipo: "music", vista: "unknown"), headers: headers
      assert_select 'select#browse-music-view option[selected][value="artist"]'
      get browse_path(tipo: "concerts", vista: "unknown"), headers: headers
      assert_select 'select#browse-concert-view option[selected][value="artist"]'

      get browse_path(carpeta: "missing"), headers: headers
      assert_response :not_found
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = previous_source
  end
end
