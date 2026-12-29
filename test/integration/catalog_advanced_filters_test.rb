require "test_helper"
require "tmpdir"

class CatalogAdvancedFiltersTest < ActionDispatch::IntegrationTest
  test "real metadata facets combine without losing genre, order, missing titles or scope" do
    previous = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("catalog-facets") do |directory|
      ENV["MELOTRON_MEDIA_SOURCE"] = directory
      {
        "Películas/Uno (1992).mp4" => ["Drama", "Directora A", "Argentina"],
        "Películas/Dos (1998).mp4" => ["Drama", "Directora B", "Argentina"],
        "Películas/Tres (2001).mp4" => ["Comedy", "Directora A", "Chile"],
        "Películas/Sin datos.mp4" => [],
        "Documentales/Fuera (1994).mp4" => ["Drama", "Fuera", "Perú"],
        "Series/Serie (1991)/S01E01.mp4" => [],
        "Música/Artista/Álbum (1995)/01 Tema.flac" => [],
        "Recitales/Artista - En vivo (1999) DVD1.mp4" => [],
        "Recitales/Artista - En vivo (1999) DVD2.mp4" => []
      }.each do |relative, fields|
        path = Pathname(directory).join(relative)
        path.dirname.mkpath
        path.write("synthetic")
        if fields.any?
          genre, director, country = fields
          path.sub_ext(".nfo").write("<movie><genre>#{genre}</genre><director>#{director}</director><country>#{country}</country></movie>")
        end
      end
      Pathname(directory).join("Series/Serie (1991)/tvshow.nfo").write(
        "<tvshow><title>Serie</title><year>1991</year><country>España</country><actor><name>Actriz A</name></actor></tvshow>"
      )
      LibraryScan.new.call
      source = MediaSource.new
      title = MediaItem.in_source(source).find_by!(title: "Uno", kind: "movie")
      title.record_catalog_metadata("test-provider", { "countries" => ["Argentina", "Uruguay"] })

      post sign_in_path, params: { profile_id: Profile.create!(name: "Facets").id }
      headers = { "Accept-Language" => "es" }

      get browse_path(tipo: "movies", carpeta: "Películas"), headers: headers
      assert_response :success
      assert_select "details.catalog-advanced-filters:not([open])"
      assert_select "#browse-decada option", text: "1990–1999"
      assert_select "#browse-anio option[value='1992']", text: "1992"
      assert_select "#browse-director option", text: "Directora A", count: 1
      assert_select "#browse-director option", text: "Fuera", count: 0
      assert_select "#browse-pais option", text: "Argentina", count: 1
      assert_select "#browse-pais option", text: "Uruguay", count: 1
      assert_select "#browse-pais option", text: "Perú", count: 0
      assert_select "#browse-compositor", count: 0

      get browse_path(tipo: "movies", carpeta: "Películas", categoria: "Drama", decada: "1990", pais: "Argentina", director: "Directora A", orden: "year"), headers: headers
      assert_response :success
      assert_select "details.catalog-advanced-filters[open]"
      assert_equal ["Uno"], css_select(".media-grid .card-title").map(&:text)
      assert_select "#browse-pais option[selected]", text: "Argentina"
      genre = css_select("form.catalog-native-filter").find { |form| form.at_css("#browse-genre") }
      assert_equal "1990", genre.at_css("input[name=decada]")["value"]
      assert_equal "Argentina", genre.at_css("input[name=pais]")["value"]
      assert_equal "Directora A", genre.at_css("input[name=director]")["value"]
      clear = css_select("a.catalog-clear-filters").first
      assert_equal browse_path(tipo: "movies", carpeta: "Películas", categoria: "Drama", orden: "year"), clear["href"]

      get browse_path(tipo: "movies", carpeta: "Películas", vista: "all"), headers: headers
      assert_includes css_select(".media-grid .card-title").map(&:text), "Sin datos"
      get browse_path(tipo: "movies", carpeta: "Películas", anio: "1998", director: "Directora A"), headers: headers
      assert_select ".empty-state"
      assert_select "#browse-anio option[selected][value='1998']"

      get browse_path(tipo: "series", pais: "España", elenco: "Actriz A"), headers: headers
      assert_response :success
      assert_select "#browse-pais option[selected]", text: "España"
      assert_select "#browse-elenco option[selected]", text: "Actriz A"
      assert_equal ["Serie"], css_select(".media-grid .card-title").map(&:text)

      get browse_path(tipo: "music", decada: "1990"), headers: headers
      assert_response :success
      assert_select "#browse-decada option[selected][value='1990']"
      assert_select "#browse-artista option", text: "Artista"
      assert_select "#browse-director", count: 0
      assert_select "#browse-pais", count: 0
      assert_equal ["Álbum"], css_select(".media-grid .card-title").map(&:text)

      get browse_path(tipo: "concerts", decada: "1990"), headers: headers
      assert_response :success
      assert_select "#browse-decada option[selected][value='1990']"
      assert_select "#browse-artista option", text: "Artista"
      assert_select ".media-grid .media-card", count: 1
      concert_link = css_select(".media-grid .media-card").first["href"]
      get concert_link, headers: headers
      assert_response :success
      assert_select ".media-grid .media-card", count: 0
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = previous
  end
end
