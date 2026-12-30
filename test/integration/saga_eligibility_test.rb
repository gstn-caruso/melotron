require "test_helper"
require "tmpdir"

class SagaEligibilityTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @previous_socket = ENV["MELOTRON_SAGA_CODEX_SOCKET"]
    @root = Dir.mktmpdir("substantive-saga")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = "/tmp/saga-fake-test.sock"
    @source = MediaSource.new
    %w[
      Anime/Solo/Temporada_1/S01E01.mp4
      Anime/Solo/Temporada_1/S01E02.mp4
      Anime/Solo/Extra/Opening.mp4
      Anime/Solo/Extra/Ending.mp4
      Anime/Solo/OAD/Special.mp4
      Anime/Franchise/S01E01.mp4
      Anime/Franchise/Películas/Film.mp4
    ].each { |relative| add_file(relative.tr("_", " ")) }
    @profile = Profile.create!(name: "Reader")
    post sign_in_path, params: { profile_id: @profile.id }
    clear_enqueued_jobs
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @previous_source
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = @previous_socket
    FileUtils.rm_rf(@root)
  end

  test "a single series with regular episodes, OVA and extras never creates a saga or queues editorial work" do
    assert_enqueued_jobs 1, only: GenerateCatalogSagaJob do
      LibraryScan.new(@source).call
    end
    assert_equal ["Anime/Franchise"], CatalogSaga.in_source_key(@source.key).pluck(:root_path)
    series = MediaCollection.in_source(@source).find_by!(relative_path: "Anime/Solo")
    assert_equal 5, series.available_items.count
    get browse_path(tipo: "series", categoria: "Anime")
    assert_select ".media-card[href=?]", media_collection_path(series), count: 1
    get media_collection_path(series, temporada: "extra")
    assert_select ".episode-list .episode-card", count: 2
    get media_collection_path(series, temporada: "ova")
    assert_select ".episode-list .episode-card", count: 1
  end

  test "an already published single-series grouping returns to its series without deleting data or enqueueing another design" do
    LibraryScan.new(@source).call
    series = MediaCollection.in_source(@source).find_by!(relative_path: "Anime/Solo")
    legacy = CatalogSaga.find_or_create_by!(source_key: @source.key, root_path: series.relative_path) { |saga| saga.title = series.title }
    legacy.members.find_or_create_by!(media_collection: series) { |member| member.assign_attributes(role: "series", evidence: "series_root") }
    series.available_items.each do |entry|
      role = if entry.relative_path.include?("/Extra/")
        "extra"
      elsif entry.relative_path.include?("/OAD/")
        "ova"
      else
        "episode"
      end
      legacy.members.find_or_create_by!(media_item: entry) { |member| member.assign_attributes(role: role, evidence: "series_membership") }
    end
    legacy.update!(summary: "Editorial histórico", editorial_order: ["collection:#{series.id}"], generation_state: "completed")
    previous = legacy.members.pluck(:id, :decision, :evidence)
    first = series.available_items.find_by!(season: 1, episode: 1)
    activity = @profile.media_activities.create!(media_item: first, position: 25, duration: 100, played_at: Time.current)
    @profile.collection_favorites.create!(media_collection: series)
    clear_enqueued_jobs
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) do
      get browse_path(tipo: "series", categoria: "Anime")
      assert_response :success
      assert_select ".media-card[href=?]", media_collection_path(series), count: 1
      assert_select ".media-card[href^=?]", "#{catalog_saga_path(legacy)}?", count: 0
      get catalog_sagas_path
      assert_select "a[href=?]", catalog_saga_path(legacy), count: 0
      get catalog_home_path
      assert_select ".media-card[href^=?]", "#{catalog_saga_path(legacy)}?", count: 0
      assert_select "#continue-watching .media-card[href=?]", media_item_path(first), count: 1
      get catalog_saga_path(legacy)
      assert_redirected_to media_collection_path(series)
      get catalog_saga_path(legacy, seccion: "ova", nav_section: "inicio", return_url: "//example.invalid")
      assert_redirected_to media_collection_path(series, temporada: "ova")
      follow_redirect!
      assert_select ".episode-list .episode-card", count: 1
      assert_select ".main-nav [aria-current]", text: "Series", count: 1
      assert_select "a[href^=?]", "#{catalog_saga_path(legacy)}?", count: 0
      get media_item_path(first, saga: legacy.id, seccion: "series-#{series.id}-season-1")
      assert_select ".detail-overview .back-link[href=?]", media_collection_path(series, temporada: "1", anchor: "series-episodes")
      assert_select ".main-nav [aria-current]", text: "Series", count: 1
      assert_nil legacy.request_generation!(force: true)
      assert_nil CatalogWorkDesignInput.resolve(@source.key, "saga:#{legacy.id}")
    end
    assert_equal previous.sort, legacy.reload.members.pluck(:id, :decision, :evidence).sort
    assert_equal "Editorial histórico", legacy.summary
    legacy.update!(generation_state: "pending", request_token: "obsolete", requested_at: 1.hour.ago)
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) do
      assert_nil legacy.claim_generation("obsolete")
      assert_nil legacy.enqueue_generation("obsolete")
    end
    assert_equal "disabled", legacy.reload.generation_state
    assert_nil legacy.request_token
    assert_equal "Editorial histórico", legacy.summary
    assert_equal ["collection:#{series.id}"], legacy.editorial_order
    assert_equal 25, activity.reload.position
    assert @profile.collection_favorites.exists?(media_collection: series)
    assert_equal 5, series.available_items.count
  end

  private

  def add_file(relative)
    path = Pathname(@root).join(relative)
    path.dirname.mkpath
    path.write("synthetic")
  end
end
