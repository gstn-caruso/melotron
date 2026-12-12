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
      post sign_in_path, params: { profile_id: Profile.create!(name: "Ana").id }

      headers = { "Accept-Language" => "es" }
      { "movies" => "Películas", "series" => "Series" }.each do |type, folder|
        get browse_path(tipo: type), headers: headers
        assert_equal %w[Alfa Bruma Cielo Delta Espejo], css_select(".media-grid .card-title").map(&:text)
        sorted_path = browse_path(tipo: type, orden: "year")
        assert_select ".browse-sort a[href=?]", sorted_path, text: "Año"

        get sorted_path, headers: headers
        assert_response :success
        assert_select ".browse-sort a[aria-current=true]", text: "Año"
        assert_equal %w[Espejo Cielo Delta Bruma Alfa], css_select(".media-grid .card-title").map(&:text)
        assert_select ".muted", text: I18n.t("catalog.no_scores_for_order", locale: :es), count: 0

        folder_path = browse_path(tipo: type, categoria: folder, orden: "year")
        assert_select "a.chip[href=?]", folder_path, text: folder
        get folder_path, headers: headers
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
