require "test_helper"
require "tmpdir"

class CatalogSagasTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @old_model = ENV["MELOTRON_SAGA_CODEX_SOCKET"]
    @old_admins = ENV["MELOTRON_ADMIN_PROFILE_IDS"]
    @root = Dir.mktmpdir("saga-page")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = ""
    @source = MediaSource.new
    %w[
      Anime/Orbit/Temporada_1/S01E01.mp4
      Anime/Orbit/Temporada_2/S02E01.mp4
      Anime/Orbit/Películas/Film.mp4
      Anime/Orbit/OAD/Special.mp4
      Anime/Orbit/Extra/Opening.mp4
      Películas/Otra.mp4
    ].each do |relative|
      file = Pathname(@root).join(relative.tr("_", " "))
      file.dirname.mkpath
      file.write("synthetic")
    end
    LibraryScan.new(@source).call
    @saga = CatalogSaga.in_source_key(@source.key).sole
    @admin = Profile.create!(name: "Admin", password: "synthetic-password")
    @reader = Profile.create!(name: "Reader")
    ENV["MELOTRON_ADMIN_PROFILE_IDS"] = @admin.id.to_s
    post sign_in_path, params: { profile_id: @reader.id }
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_source
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = @old_model
    ENV["MELOTRON_ADMIN_PROFILE_IDS"] = @old_admins
    FileUtils.rm_rf(@root)
  end

  test "the saga route is local, available, grouped by recorded roles and contains no duplicate works or new inference" do
    FileUtils.rm_rf(@root)
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) do
      get catalog_sagas_path
      assert_response :success
      assert_select "a[href=?]", catalog_saga_path(@saga), count: 1
      get catalog_saga_path(@saga)
      assert_response :success
      assert_select "h1", text: "Orbit"
      assert_select ".saga-overview .detail-cover img", count: 0
      assert_select "#saga-season-0-title", text: "Temporada 1"
      assert_select "#saga-season-1-title", text: "Temporada 2"
      assert_select "#saga-ova-title", text: "OVA / OAD"
      assert_select "#saga-extra-title", text: "Extras"
      assert_select ".media-grid[data-remote-grid] .media-card", count: 5
      assert_select ".saga-series-link", count: 1
      links = css_select(".media-grid .media-card, .saga-series-link").map { |card| card["href"] }
      assert_equal links.uniq, links
      assert_select ".media-grid .media-card img", count: 0
      assert_select "a[href=?]", edit_catalog_saga_path(@saga), count: 0
    end
  end

  test "only protected administration can correct members and add an explicit work from the same source" do
    get edit_catalog_saga_path(@saga)
    assert_response :forbidden
    patch catalog_saga_path(@saga), params: { title: "Bad" }
    assert_response :forbidden
    post regenerate_catalog_saga_path(@saga)
    assert_response :forbidden

    post sign_in_path, params: { profile_id: @admin.id, password: "synthetic-password" }
    get edit_catalog_saga_path(@saga)
    assert_response :success
    assert_select "input[name=title]"
    excluded = @saga.members.find_by!(role: "movie")
    new_entry = MediaItem.in_source(@source).find_by!(relative_path: "Películas/Otra.mp4")
    patch catalog_saga_path(@saga), params: { title: "Orbit confirmado", summary: "Texto confirmado",
      exclude: [excluded.reference], add_reference: media_item_path(new_entry), add_role: "movie" }
    assert_redirected_to catalog_saga_path(@saga)
    follow_redirect!
    assert_select "h1", text: "Orbit confirmado"
    assert_select ".detail-description", text: "Texto confirmado"
    assert_select ".media-card[href=?]", media_item_path(new_entry)
    assert_select ".media-card[href=?]", media_item_path(excluded.entry), count: 0

    post sign_in_path, params: { profile_id: @reader.id }
    get media_item_path(new_entry)
    assert_response :success
    assert_select "a[href=?]", catalog_saga_path(@saga), text: /Orbit confirmado/
    assert_equal "included", @saga.members.find_by!(media_item_id: new_entry.id).decision
  end

  test "a saga cannot leak another source" do
    other = CatalogSaga.create!(source_key: "other", root_path: "Anime/Foreign", title: "Foreign")
    get catalog_saga_path(other)
    assert_response :not_found
  end
end
