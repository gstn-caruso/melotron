require "test_helper"
require "tmpdir"

class CatalogWorkDesignTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  FakeModel = Struct.new(:response, :calls, :enabled) do
    def enabled? = enabled
    def generate(**input)
      calls << input
      response.respond_to?(:call) ? response.call : response
    end
  end
  FakeArtifact = Data.define(:bytes, :digest, :width, :height, :content_type)
  VALID = { "overview_variant" => "editorial", "cover" => { "palette" => "dusk", "motif" => "orbit", "typography" => "classic" } }.freeze
  PNG = ("\x89PNG\r\n\x1A\n".b + [13].pack("N") + "IHDR" + [600, 900].pack("NN")).freeze

  setup do
    @source = MediaSource.new
    @entry = MediaItem.create!(source_key: @source.key, kind: "movie", title: "Fixture film", year: 2001,
      category: "Películas", relative_path: "Películas/Fixture.mp4", search_text: "fixture", byte_size: 100,
      file_modified_at: Time.current, scan_token: "test")
    @model = FakeModel.new(VALID, [], true)
    @renderer = ->(**args) { FakeArtifact.new(PNG, "a" * 64, 600, 900, "image/png") }
    @directory = Dir.mktmpdir
    @store = CatalogWorkDesignArtifact.new(root: @directory)
  end

  teardown do
    FileUtils.remove_entry(@directory)
  end

  test "disabled provider never queues, calls or renders; explicit eligible reference deduplicates requests" do
    @model.enabled = false
    assert_no_enqueued_jobs do
      assert_nil request
    end
    assert_empty @model.calls
    @model.enabled = true
    token = request
    assert token
    assert_nil request
    assert_equal 1, CatalogWorkDesign.count
  end

  test "publishes verified persisted presentation without personal information or raw path" do
    profile = Profile.create!(name: "private-marker")
    @entry.rate_by(profile, 9)
    token = request
    design = CatalogWorkDesign.last
    assert generate(design, token)
    design.reload
    assert_equal "completed", design.generation_state
    assert_equal VALID, design.published_payload
    assert_equal "gpt-6.2-sol", design.published_model
    assert_equal Digest::SHA256.hexdigest(PNG), design.artifact_digest
    assert_equal PNG, File.binread(@store.path(design.artifact_digest))
    assert_equal design, CatalogWorkDesign.published_for(@entry, locale: :es)
    assert_equal 1, @model.calls.size
    serialized = @model.calls.first.to_json
    assert_includes serialized, "Fixture film"
    refute_includes serialized, "private-marker"
    refute_includes serialized, @entry.relative_path
    assert_nil request
  end

  test "soft metadata change preserves last valid design until fresh result; personal votes do not request again" do
    design = publish
    @entry.update!(description: "New verified description")
    assert_equal design, CatalogWorkDesign.published_for(@entry, locale: :es)
    @model.response = VALID.merge("unexpected" => "ignore")
    token = request
    assert token
    refute generate(design.reload, token)
    assert_equal "failed", design.reload.generation_state
    assert_equal VALID, design.published_payload
    assert_equal design, CatalogWorkDesign.published_for(@entry, locale: :es)
    assert_nil request
    assert CatalogWorkDesign.request(@entry, locale: :es, model: @model, pilot: ["item:#{@entry.id}"], retry_failed: true)
  end

  test "replacement file invalidates publication and stale response is not promoted" do
    design = publish
    @entry.update!(byte_size: 200)
    assert_nil CatalogWorkDesign.published_for(@entry, locale: :es)
    @model.response = -> { @entry.update!(title: "Replaced fixture"); VALID }
    token = request
    refute generate(design.reload, token)
    assert_nil CatalogWorkDesign.published_for(@entry, locale: :es)
  end

  test "renderer failure preserves last valid publication and refuses malformed cover choices" do
    design = publish
    @entry.update!(description: "Changed description")
    token = request
    @renderer = ->(**_) { raise CatalogWorkDesignArtifact::Invalid }
    refute generate(design.reload, token)
    assert_equal VALID, design.reload.published_payload
    assert_equal "artifact", design.generation_error
    @entry.update!(description: "Another changed description")
    @model.response = { "overview_variant" => "compact", "cover" => VALID.fetch("cover").merge("motif" => "<script>") }
    refute generate(design.reload, request)
    assert_equal "invalid_response", design.reload.generation_error
  end

  test "manual cover wins and unavailable or cross-source works cannot be fetched" do
    design = publish
    @entry.store_manual_metadata!({ "title" => "Corrected title" })
    assert_nil CatalogWorkDesign.published_for(@entry, locale: :es)
    @entry.store_manual_metadata!({ "artwork" => "c" * 64 })
    assert_nil design.cover_path_for(@entry, store: @store)
    @entry.update!(available: false)
    assert_nil CatalogWorkDesign.published_for(@entry, locale: :es)
    assert_nil CatalogWorkDesignInput.resolve(@source.key, "item:#{@entry.id}")
    assert_nil CatalogWorkDesignInput.resolve("other", "item:#{@entry.id}")
  end

  test "album publication is invalidated if the indexed leading track is replaced" do
    album = MediaCollection.create!(source_key: @source.key, kind: "album", title: "Fixture album", category: "Música",
      relative_path: "Musica/Fixture", search_text: "fixture", scan_token: "test")
    track = MediaItem.create!(source_key: @source.key, media_collection: album, kind: "track", title: "Track", category: "Música",
      relative_path: "Musica/Fixture/01.mp3", search_text: "track", track: 1, scan_token: "test", byte_size: 42, file_modified_at: Time.current)
    input = CatalogWorkDesignInput.new(album, locale: :es)
    assert input.supported?
    digest = input.identity_digest
    track.update!(byte_size: 43)
    refute_equal digest, CatalogWorkDesignInput.new(album.reload, locale: :es).identity_digest
  end

  test "saga input excludes hidden and cross-source members; manual cover cannot be bypassed" do
    saga = CatalogSaga.create!(source_key: @source.key, root_path: "Sagas/Fixture", title: "Fixture saga")
    member = saga.members.create!(media_item: @entry, role: "movie", evidence: "manual")
    input = CatalogWorkDesignInput.new(saga, locale: :es)
    assert_equal [{ "title" => @entry.title, "kind" => "movie", "year" => 2001 }], input.inventory.fetch("works")
    token = CatalogWorkDesign.request(saga, locale: :es, model: @model, pilot: ["saga:#{saga.id}"])
    design = CatalogWorkDesign.last
    assert CatalogWorkDesignGeneration.new(design, model: @model, renderer: @renderer, store: @store,
      pilot: ["saga:#{saga.id}"]).call(token)
    assert design.reload.cover_path_for(saga, store: @store)
    saga.update!(manual_cover_reference: member.reference)
    assert_nil design.cover_path_for(saga, store: @store)
    member.update!(decision: "excluded")
    assert_nil CatalogWorkDesign.published_for(saga.reload, locale: :es)
  end

  test "a running request cannot be requeued even if metadata changes during generation" do
    token = request
    design = CatalogWorkDesign.last
    assert design.claim(token)
    @entry.update!(description: "Soft change")
    assert_nil request
    refute design.finish(token, generation_state: "completed")
    assert_equal "stale", design.reload.generation_error
    assert request
  end

  test "pilot ceiling, locale and unsupported kind are fail closed" do
    assert_nil CatalogWorkDesign.request(@entry, locale: :es, model: @model, pilot: ["item:#{@entry.id}", "item:7", "item:8", "item:9"])
    assert_nil CatalogWorkDesign.request(@entry, locale: :fr, model: @model, pilot: ["item:#{@entry.id}"])
    @entry.update!(kind: "track")
    assert_nil request
    assert_empty @model.calls
  end

  private

  def request
    CatalogWorkDesign.request(@entry, locale: :es, model: @model, pilot: ["item:#{@entry.id}"])
  end

  def generate(design, token)
    CatalogWorkDesignGeneration.new(design, model: @model, renderer: @renderer, store: @store,
      pilot: ["item:#{@entry.id}"]).call(token)
  end

  def publish
    token = request
    design = CatalogWorkDesign.last
    assert generate(design, token)
    design.reload
  end
end
