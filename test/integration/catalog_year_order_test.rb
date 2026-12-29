require "test_helper"
require "tmpdir"

class CatalogYearOrderTest < ActionDispatch::IntegrationTest
  test "orders movies and series by newest year, then title, with unknown years last" do
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("melotron-catalog-years") do |directory|
      ENV["MELOTRON_MEDIA_SOURCE"] = directory
      root = Pathname(directory)
      ["Alfa", "Bruma (1992)", "Delta (2024)", "Cielo (2024)"].each do |title|
        add_file(root, "Películas/#{title}.mp4")
        add_file(root, "Series/#{title}/S01E01.mp4")
      end
      add_file(root, "Cine Argentino/Espejo (2025).mp4")
      add_file(root, "Animes/Espejo (2025)/S01E01.mp4")
      LibraryScan.new.call
      items = MediaItem.in_source(MediaSource.new)
      items.where(category: "Películas", kind: "movie").update_all(genres: ["Drama"])
      items.where(category: "Series", kind: "episode").update_all(genres: ["Drama"])
      film = items.find_by!(kind: "movie", title: "Espejo")
      film.update!(catalog_metadata: {
        "identity" => film.catalog_identity,
        "sources" => { "cinemeta" => { "genres" => ["black comedy film"] } }
      })
      MediaCollection.in_source(MediaSource.new).find_by!(kind: "series", title: "Espejo")
        .update!(nfo_metadata: { "genres" => ["Comedia", "Comedy"] })
      post sign_in_path, params: { profile_id: Profile.create!(name: "Ana").id }

      headers = { "Accept-Language" => "es" }
      %w[movies series].each do |type|
        get browse_path(tipo: type), headers: headers
        assert_equal %w[Alfa Bruma Cielo Delta Espejo], css_select('[aria-labelledby="browse-result-0-title"] .media-grid .card-title').map(&:text)
        sorted_path = browse_path(tipo: type, orden: "year")
        assert_select "select#browse-sort option[value=year]", text: "Año"

        get sorted_path, headers: headers
        assert_response :success
        assert_select "select#browse-sort option[selected][value=year]", text: "Año"
        assert_equal %w[Espejo Cielo Delta Bruma Alfa], css_select(".media-grid .card-title").map(&:text)
        assert_select ".muted", text: I18n.t("catalog.no_scores_for_order", locale: :es), count: 0

        genre_path = browse_path(tipo: type, categoria: "Drama", orden: "year")
        assert_select "select#browse-genre option", text: "Drama"
        assert_select 'select#browse-genre option', text: "Comedia", count: 1
        genre_form = css_select("form.catalog-native-filter").find { |f| f.at_css("select#browse-genre") }
        assert_equal "year", genre_form.at_css("input[name=orden]")["value"]
        assert_equal type, genre_form.at_css("input[name=tipo]")["value"]
        get genre_path, headers: headers
        assert_equal %w[Cielo Delta Bruma Alfa], css_select(".media-grid .card-title").map(&:text)
      end
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
  end

  private

  def add_file(root, relative_path)
    file = root.join(relative_path)
    file.dirname.mkpath
    file.write("indexed media")
  end
end
