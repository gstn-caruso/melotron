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
    Array(@backdrops).each { |path| FileUtils.rm_f(path) }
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

  test "a verified identifying work with only a cached backdrop still gets a real poster" do
    backdrop(@main)
    assert_equal({ fondo: 1, cache: 1 }, CatalogSagaArtwork.new(@main).route_params)
    assert_equal 1, import([@saga.id])
    assert_equal [["images.metahub.space", "/poster/medium/tt1000002/img"]], @calls
    assert_equal({ poster: 1, cache: 1 }, CatalogSagaArtwork.new(@main.reload).route_params)
    assert_equal 0, import([@saga.id])
  end

  test "an unverified franchise representative with backdrop falls back to the earliest verified work" do
    @saga.update!(title: "A franchise")
    @main.imdb_title_match.destroy!
    @main.update!(year: 2007)
    @secondary.update!(year: 2012)
    @secondary.imdb_title_match.update!(media_identity: @secondary.imdb_match_identity)
    later = movie("A franchise finale", "tt1000009")
    later.update!(year: 2021)
    later.imdb_title_match.update!(media_identity: later.imdb_match_identity)
    later_member = @saga.members.create!(media_item: later, role: "movie", evidence: "manual")
    @saga.update!(editorial_order: [@main_member.reference, later_member.reference, @secondary_member.reference], cover_reference: @main_member.reference)
    backdrop(@main)
    assert_equal @main_member.reference, @saga.reload.cover_member.reference
    assert_equal 1, import([@saga.id])
    assert_equal [["images.metahub.space", "/poster/medium/tt1000001/img"]], @calls
    assert_equal @secondary_member.reference, @saga.reload.cover_member.reference
    assert_equal 0, import([@saga.id])
    assert_nil CommercialPosters.path(later)
  end

  test "a provider miss keeps the existing backdrop and does not try a second work" do
    @saga.update!(title: "A franchise", cover_reference: @main_member.reference)
    @main.imdb_title_match.destroy!
    backdrop(@main)
    calls = @calls
    @posters.define_singleton_method(:get) do |host, resource|
      calls << [host, resource]
      ["404", nil]
    end
    assert_equal 0, import([@saga.id])
    assert_equal [["images.metahub.space", "/poster/medium/tt1000001/img"]], @calls
    assert_equal @main_member.reference, @saga.reload.cover_member.reference
  end

  test "a manually chosen backdrop remains explicit and does not fetch another work" do
    backdrop(@main)
    @main.imdb_title_match.destroy!
    @saga.update!(manual_cover_reference: @main_member.reference)
    assert_equal 0, import([@saga.id])
    assert_empty @calls
    assert_equal @main_member.reference, @saga.reload.cover_member.reference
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

  def backdrop(entry)
    path = MediaFiles.new(entry, @source).send(:artifact_path, "backdrop.webp")
    FileUtils.mkdir_p(path.dirname)
    assert system("ffmpeg", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "color=s=48x32",
      "-frames:v", "1", "-c:v", "libwebp", "-threads", "1", path.to_s)
    (@backdrops ||= []) << path
  end

  def import(ids) = CatalogSagaCoverImport.new(@source, posters: @posters).call(ids)

  def movie(title, id)
    item = MediaItem.create!(source_key: @source.key, relative_path: "Películas/#{title}.mp4", kind: "movie",
      category: "Películas", title: title, search_text: MediaText.normalize(title), scan_token: "test",
      byte_size: 1, file_modified_at: Time.current)
    item.create_imdb_title_match!(imdb_id: id, media_identity: item.imdb_match_identity, rating: 8)
    item
  end
end
