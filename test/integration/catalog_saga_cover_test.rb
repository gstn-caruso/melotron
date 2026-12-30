require "test_helper"
require "tmpdir"

class CatalogSagaCoverTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @old_socket = ENV["MELOTRON_SAGA_CODEX_SOCKET"]
    @root = Dir.mktmpdir("saga-cover")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = ""
    @source = MediaSource.new
    @saga = CatalogSaga.create!(source_key: @source.key, root_path: "Series/Franquicia", title: "North Star")
    @spinoff = collection("A Story from the North", "SpinOff")
    @main = collection("NORTH STAR", "Main")
    @secondary_member = @saga.members.create!(media_collection: @spinoff, role: "series", evidence: "manual")
    @main_member = @saga.members.create!(media_collection: @main, role: "series", evidence: "manual")
    @saga.update!(editorial_order: [@secondary_member.reference, @main_member.reference], cover_reference: @secondary_member.reference)
    @profile = Profile.create!(name: "Reader")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_source
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = @old_socket
    FileUtils.remove_entry(@root)
  end

  test "the eponymous artwork wins over an editorial spinoff on cards and detail" do
    assert_no_enqueued_jobs do
      assert_cover @main
      get catalog_home_path
      assert_response :success
      assert_select "a#catalog_saga_#{@saga.id} img[src=?]", collection_art_path(@main, cache: 1)
    end
    assert_equal @secondary_member.reference, @saga.reload.cover_reference
  end

  test "manual cover wins; an excluded or unavailable manual choice cannot hide usable artwork" do
    third = collection("Another story", "Third")
    third.update!(artwork_path: nil)
    @saga.members.create!(media_collection: third, role: "series", evidence: "manual")
    @saga.update!(manual_cover_reference: @secondary_member.reference)
    assert_cover @spinoff
    artwork = @spinoff.artwork_path
    @spinoff.update!(artwork_path: nil)
    assert_cover @main
    @spinoff.update!(artwork_path: artwork)
    @secondary_member.update!(decision: "excluded")
    assert_cover @main
    @secondary_member.update!(decision: "included")
    @spinoff.update!(available: false)
    assert_cover @main
  end

  test "when homonymous artwork is absent, use the available alternative without changing stored choices" do
    @main.update!(artwork_path: nil)
    assert_cover @spinoff
    @spinoff.update!(artwork_path: nil)
    get catalog_saga_path(@saga)
    assert_response :success
    assert_select ".saga-overview .detail-cover img", count: 0
    assert_equal @secondary_member.reference, @saga.reload.cover_reference
  end

  test "missing collection cover checks only cached own chapters and never extracts from source" do
    @main.update!(artwork_path: nil)
    @spinoff.update!(artwork_path: nil)
    items = [1, 2].map do |index|
      MediaItem.create!(source_key: @source.key, media_collection: @main, kind: "episode",
        category: "Series", title: "Chapter #{index}", relative_path: "Series/Franquicia/Main/#{index}.mp4",
        search_text: "chapter", season: 1, episode: index, byte_size: 1, file_modified_at: Time.current, scan_token: "test")
    end
    get collection_art_path(@main, poster: 1, cache: 1)
    assert_response :not_found
    file = MediaFiles.new(items.last, @source).send(:artifact_path, "art.webp")
    FileUtils.mkdir_p(file.dirname)
    File.binwrite(file, "RIFF\x00\x00\x00\x00WEBP".b)
    get collection_art_path(@main, poster: 1, cache: 1)
    assert_response :success
    assert_equal "image/webp", response.media_type
    get catalog_saga_path(@saga)
    assert_response :success
    assert_select "section[aria-labelledby=saga-series-title] .media-card img[src=?]", collection_art_path(@main, poster: 1, cache: 1)
  ensure
    FileUtils.rm_f(file) if file
  end

  test "an exact indexed original title identifies the main work without fuzzy matches" do
    @main.update!(title: "Estrella del norte", original_title: "North Star")
    assert_cover @main
    @main.update!(artwork_path: nil)
    assert_equal @main_member.reference, @saga.representative_member.reference
    assert_cover @spinoff
    exact = collection("North Star", "Exact")
    @saga.members.create!(media_collection: exact, role: "series", evidence: "manual")
    assert_cover exact
  end

  test "article differences are allowed but exact title has priority" do
    @main.update!(title: "The North Star")
    assert_cover @main
    exact = collection("North Star", "Exact")
    @saga.members.create!(media_collection: exact, role: "series", evidence: "manual")
    assert_cover exact
  end

  private

  def collection(title, folder)
    artwork = "Series/#{folder}/poster.png"
    path = Pathname(@root).join(artwork)
    path.dirname.mkpath
    path.write("indexed fixture")
    MediaCollection.create!(source_key: @source.key, title: title, category: "Series", kind: "series",
      relative_path: "Series/#{folder}", artwork_path: artwork, search_text: MediaText.normalize(title), scan_token: "test")
  end

  def assert_cover(entry)
    get catalog_sagas_path
    assert_response :success
    assert_select "a#catalog_saga_#{@saga.id} img[src=?]", collection_art_path(entry, cache: 1)
    get catalog_saga_path(@saga)
    assert_response :success
    assert_select ".saga-overview .detail-cover img[src=?]", collection_art_path(entry, cache: 1)
  end
end
