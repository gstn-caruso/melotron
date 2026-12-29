require "test_helper"
require "tmpdir"

class CatalogSagaCoverImportTest < ActiveSupport::TestCase
  setup do
    @previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("saga-poster-pilot")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    @saga = CatalogSaga.create!(source_key: @source.key, root_path: "Sagas/Fixture", title: "North Star")
    @secondary = movie("North Star: Origins", "tt1000001")
    @main = movie("The North Star", "tt1000002")
    @irrelevant = movie("Unrelated", "tt1000003")
    @secondary_member = @saga.members.create!(media_item: @secondary, role: "movie", evidence: "manual")
    @main_member = @saga.members.create!(media_item: @main, role: "movie", evidence: "manual")
    @saga.update!(editorial_order: [@secondary_member.reference, @main_member.reference], cover_reference: @secondary_member.reference)
    path = File.join(@root, "portrait.png")
    assert system("ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "color=s=32x48",
      "-frames:v", "1", "-threads", "1", path)
    image = File.binread(path)
    calls = @calls = []
    @posters = CommercialPosters.new(@source)
    @posters.define_singleton_method(:get) do |host, resource|
      calls << [host, resource]
      ["200", image]
    end
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @previous_source
    FileUtils.rm_rf(Rails.root.join("storage", "posters", @source.key))
    FileUtils.remove_entry(@root)
  end

  test "the saga pilot imports only the identifying work by current verified IMDb and never sweeps the library" do
    posters = @posters
    job = ImportCommercialPostersJob.new(@source.key, [@saga.id])
    job.define_singleton_method(:poster_importer) { |_source| posters }
    fresh = MediaItem.find(@main.id)
    assert_nil CommercialPosters.path(fresh)
    assert_not fresh.association(:imdb_title_match).loaded?, "unnecessary verified identity query on a pre-import card"
    assert_equal 1, job.perform_now
    assert_equal [["images.metahub.space", "/poster/medium/tt1000002/img"]], @calls
    assert CommercialPosters.path(@main)
    assert_nil CommercialPosters.path(@secondary)
    assert_nil CommercialPosters.path(@irrelevant)
    assert_equal @main_member.reference, @saga.reload.cover_member.reference
    assert_equal 0, import([@saga.id])
    assert_equal 1, @calls.length
    assert_equal @secondary_member.reference, @saga.reload.cover_reference
  end

  test "art already indexed, manual decisions and rejected or stale identity never trigger requests" do
    @main.update!(artwork_path: "Películas/existing.png")
    assert_equal 0, import([@saga.id])
    @main.update!(artwork_path: nil)
    @saga.update!(manual_cover_reference: @secondary_member.reference)
    @secondary.update!(artwork_path: "Películas/existing.png")
    assert_equal 0, import([@saga.id])
    @saga.update!(manual_cover_reference: nil)
    @main.update!(title: "Corrected", original_title: "North Star")
    assert_equal 0, import([@saga.id])
    assert_empty @calls
  end

  test "the original one-argument job still dispatches its global importer" do
    importer = Object.new
    importer.define_singleton_method(:import) { :global_import }
    job = ImportCommercialPostersJob.new(@source.key)
    job.define_singleton_method(:poster_importer) { |_source| importer }
    assert_equal :global_import, job.perform_now
  end

  test "invalid or empty scope and wrong source fail closed without falling back to a global import" do
    foreign = CatalogSaga.create!(source_key: "other-volume", title: "Foreign", root_path: "Foreign")
    [nil, [], [@saga.id.to_s], [@saga.id, @saga.id], [@saga.id, foreign.id], [@saga.id, 999_999], [1,2,3,4]].each do |scope|
      assert_equal 0, import(scope)
      assert_equal 0, ImportCommercialPostersJob.perform_now(@source.key, scope)
    end
    assert_nil ImportCommercialPostersJob.perform_now("other-key", [@saga.id])
    assert_empty @calls
  end

  test "an identity change during a scoped download does not publish an obsolete cover" do
    poster_bytes = File.binread(File.join(@root, "portrait.png"))
    main = @main
    @posters.define_singleton_method(:get) do |_host, _resource|
      main.imdb_title_match.update!(imdb_id: "tt1000009")
      ["200", poster_bytes]
    end
    assert_equal 0, import([@saga.id])
    assert_nil CommercialPosters.path(@main.reload)
  end

  test "a scoped cache for a formerly verified ID cannot represent a replacement verified ID" do
    assert_equal 1, import([@saga.id])
    stale = CommercialPosters.path(@main.reload)
    assert stale
    @main.imdb_title_match.update!(imdb_id: "tt1000009")
    assert_nil CommercialPosters.path(@main.reload)
    assert File.file?(stale)
  end

  test "a rejected verified identity is never requested even when the original match still exists" do
    @main.imdb_match_decisions.create!(imdb_id: "tt1000002", status: "rejected", media_identity: @main.imdb_match_identity)
    assert_equal 0, import([@saga.id])
    assert_empty @calls
  end

  test "a local IMDb hint without verified identity cannot be used in the saga pilot" do
    @main.imdb_title_match.destroy!
    @main.update!(imdb_id: "tt1000002")
    assert_equal 0, import([@saga.id])
    assert_empty @calls
  end

  private

  def import(ids) = CatalogSagaCoverImport.new(@source, posters: @posters).call(ids)

  def movie(title, id)
    item = MediaItem.create!(source_key: @source.key, relative_path: "Películas/#{title}.mp4", kind: "movie",
      category: "Películas", title: title, search_text: MediaText.normalize(title), scan_token: "test",
      byte_size: 1, file_modified_at: Time.current)
    item.create_imdb_title_match!(imdb_id: id, media_identity: item.imdb_match_identity, rating: 8)
    item
  end
end
