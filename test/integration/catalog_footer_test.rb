require "test_helper"
require "tmpdir"

class CatalogFooterTest < ActionDispatch::IntegrationTest
  test "catalog footer shows source-scoped incorporation and honest empty state" do
    previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir do |root|
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      profile = Profile.create!(name: "Pie de catálogo")
      post sign_in_path, params: { profile_id: profile.id }
      get favorites_path, headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select "main.page footer.catalog-footer", count: 1 do
        assert_select ".catalog-footer-version", text: "Melotron · Sin versión"
        assert_select ".catalog-footer-wikidata a[href=\"https://www.wikidata.org/\"]", text: "Datos de Wikidata", count: 1
        assert_select ".catalog-footer-last-added", text: "Última incorporación al catálogo: Sin incorporaciones"
      end

      path = Pathname(root).join("Películas/Prueba.mp4")
      path.dirname.mkpath
      path.write("video sintético")
      source = MediaSource.new
      LibraryScan.new(source).call
      MediaItem.in_source(source).sole.update_columns(created_at: Time.utc(2026, 12, 24, 15, 45))
      # Reading the footer does not inspect the NAS even if it is inaccessible.
      path.delete
      get favorites_path, headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select "footer.catalog-footer .catalog-footer-last-added time[datetime='2026-12-24T12:45:00-03:00']", text: "24/12/2026 12:45 ART"
      get catalog_search_path, headers: { "Accept-Language" => "en" }
      assert_response :success
      assert_select "footer.catalog-footer .catalog-footer-last-added", text: /Last addition to the catalog/
      assert_select "footer.catalog-footer .catalog-footer-wikidata a", text: "Data courtesy of Wikidata", count: 1
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = previous_source
  end
end
