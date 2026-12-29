require "test_helper"
require "tmpdir"

class CatalogWorkHeaderTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @old_location = ENV["MELOTRON_MEDIA_SOURCE"]
    @old_bridge = ENV["MELOTRON_SAGA_CODEX_SOCKET"]
    @root = Dir.mktmpdir("work-header")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = ""
    @source = MediaSource.new
    %w[Películas/Faro.mp4 Documental/Isla.mp4 Recitales/Mar.mp4 Anime/Orbita/S01E01.mp4 Anime/Orbita/Películas/Origen.mp4 Música/Artista/Disco/01-Cancion.flac].each do |relative|
      path = Pathname(@root).join(relative)
      path.dirname.mkpath
      path.write("synthetic metadata only")
    end
    LibraryScan.new(@source).call
    @profile = Profile.create!(name: "Fixture reader")
    post sign_in_path, params: { profile_id: @profile.id }
    @artifacts = []
  end

  teardown do
    @artifacts.each { |path| FileUtils.rm_f(path) }
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_location
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = @old_bridge
    FileUtils.rm_rf(@root)
  end

  test "a stored Sol design changes only the work header and uses the authorized PNG route" do
    movie = MediaItem.in_source(@source).find_by!(title: "Faro")
    get media_item_path(movie)
    assert_response :success
    assert_select "header.detail-overview:not([data-work-design])"
    assert_select "header .detail-cover img[src=?]", media_art_path(movie, poster: 1)
    design = publish(movie, "editorial")
    assert_no_enqueued_jobs do
      get media_item_path(movie)
    end
    assert_response :success
    assert_select "header.detail-overview[data-work-design=editorial] .detail-cover img[src=?]", catalog_work_design_cover_path(design)
    assert_select "header h1", text: "Faro"
    assert_select "header .detail-actions a[href=?]", media_item_path(movie, reproducir: 1)
    assert_select ".screen-file-details", count: 1
    assert_select "header [data-cover-original]", count: 0
    get catalog_work_design_cover_path(design)
    assert_response :success
    assert_equal "image/png", response.media_type
  end

  test "manual artwork takes precedence and replacement removes stale designs without generation" do
    movie = MediaItem.in_source(@source).find_by!(title: "Faro")
    design = publish(movie, "compact")
    manual = CatalogCoverRenderer.new(title: "Manual", year: nil, kind: "movie", reference: "fixture:manual",
      spec: { "palette" => "amber", "motif" => "horizon", "typography" => "bold" }).render.bytes
    upload_path = File.join(@root, "manual-upload.png")
    File.binwrite(upload_path, manual)
    upload = Rack::Test::UploadedFile.new(upload_path, "image/png")
    movie.store_manual_metadata!({ "artwork" => ManualArtwork.new(movie).store(upload) })
    @artifacts << ManualArtwork.path(movie)
    assert_no_enqueued_jobs { get media_item_path(movie) }
    assert_select "header .detail-cover img[src=?]", media_art_path(movie, poster: 1)
    assert_select "header .detail-cover img[src=?]", catalog_work_design_cover_path(design), count: 0
    get media_art_path(movie, poster: 1)
    assert_response :success
    assert_equal "image/webp", response.media_type
    movie.store_manual_metadata!({})
    movie.update!(byte_size: movie.byte_size + 1)
    assert_no_enqueued_jobs { get media_item_path(movie) }
    assert_select "header.detail-overview:not([data-work-design])"
    assert_select "header .detail-cover img[src=?]", media_art_path(movie, poster: 1)
  end

  test "a generated design coexists with the indexed original and retains the existing art endpoint" do
    movie = MediaItem.in_source(@source).find_by!(title: "Faro")
    original = CatalogCoverRenderer.new(title: "Ilustración previa", year: nil, kind: "movie", reference: "fixture:original",
      spec: { "palette" => "mono", "motif" => "mosaic", "typography" => "minimal" }).render.bytes
    File.binwrite(File.join(@root, "Películas", "Faro.png"), original)
    movie.update!(artwork_path: "Películas/Faro.png")
    design = publish(movie, "editorial")
    get media_item_path(movie)
    assert_select "header .detail-cover img[src=?]", catalog_work_design_cover_path(design)
    assert_select "button[data-cover-original=?]", media_art_path(movie, cache: 1), text: "Ver carátula original"
    get media_art_path(movie, cache: 1)
    assert_response :success
    assert_equal original, response.body.b
    get media_item_path(movie), headers: { "Accept-Language" => "en" }
    assert_select "header.detail-overview:not([data-work-design])"
    assert_select "header .detail-cover img[src=?]", media_art_path(movie, poster: 1)
  end

  test "video, series, album and saga use the same bounded header without changing their body" do
    video = MediaItem.in_source(@source).find_by!(category: "Recitales")
    series = MediaCollection.in_source(@source).find_by!(kind: "series")
    album = MediaCollection.in_source(@source).find_by!(kind: "album")
    saga = CatalogSaga.in_source_key(@source.key).sole
    [[video, media_item_path(video), ".screen-file-details", ".detail-landscape"],
      [series, media_collection_path(series), ".series-episodes", ".detail-poster"],
      [album, media_collection_path(album), ".album-tracks", ".detail-cover"],
      [saga, catalog_saga_path(saga), "#saga-episode-results", ".detail-poster"]].each do |entry, url, body, ratio|
      design = publish(entry, "compact")
      assert_no_enqueued_jobs { get url }
      assert_response :success
      assert_select "header[data-work-design=compact] #{ratio} img[src=?]", catalog_work_design_cover_path(design)
      assert_select "header h1", text: entry.display_title
      assert_select body, count: 1
    end
  end

  private

  def publish(entry, variant)
    input = CatalogWorkDesignInput.new(entry, locale: :es)
    spec = { "palette" => "ocean", "motif" => "orbit", "typography" => "classic" }
    artifact = CatalogCoverRenderer.new(title: input.title, year: input.year, kind: input.kind, reference: input.reference, spec: spec).render
    digest = CatalogWorkDesignArtifact.new.store(artifact, kind: input.kind)
    @artifacts << CatalogWorkDesignArtifact.new.path(digest, kind: input.kind)
    CatalogWorkDesign.create!(source_key: entry.source_key, reference: input.reference, locale: "es", identity_digest: input.identity_digest,
      input_signature: input.signature, generation_state: "completed", published_identity_digest: input.identity_digest,
      published_signature: input.signature, published_payload: { "overview_variant" => variant, "cover" => spec },
      published_model: CatalogWorkDesignModel::MODEL, artifact_digest: digest, generated_at: Time.current)
  end
end
