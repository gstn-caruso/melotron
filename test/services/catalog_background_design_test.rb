require "test_helper"
require "tmpdir"
require_relative "../support/catalog_work_design_png"

class CatalogBackgroundDesignTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  COVER = { "overview_variant" => "editorial", "cover" => { "palette" => "dusk", "motif" => "orbit", "typography" => "classic" } }.freeze
  Model = Struct.new(:response, :calls, :enabled) do
    def enabled? = enabled
    def generate(**args)
      calls << args
      response.respond_to?(:call) ? response.call : response
    end
  end
  Poster = Struct.new(:current) do
    def fingerprint(_entry) = current
  end
  Artifact = Data.define(:bytes, :digest, :width, :height, :content_type)

  setup do
    @film = film("First")
    @film.update!(description: "Ambientada en el Japón feudal, una historia de viajeros.")
    @ref = "item:#{@film.id}"
    @model = Model.new(COVER, [], true)
    @directory = Dir.mktmpdir
    @store = CatalogWorkDesignArtifact.new(root: @directory)
    @renderer_count = 0
    @renderer = ->(**_) { @renderer_count += 1; Artifact.new(CatalogWorkDesignPng.bytes, "a" * 64, 600, 900, "image/png") }
  end

  teardown { FileUtils.remove_entry(@directory) }

  test "one persisted plan publishes background and new cover together; repeat fingerprint does not request" do
    evidence = snapshot(@film)
    @model.response = result(evidence)
    token = request(@film, evidence)
    design = CatalogWorkDesign.find_by!(reference: @ref)
    assert generate(design, token, evidence)
    assert_equal 1, @renderer_count
    assert_equal 1, @model.calls.size
    assert_equal "amber", @model.calls.sole.fetch(:inventory).fetch("poster_palette")
    refute_includes @model.calls.to_json, evidence.fetch("digest")
    refute_includes @model.calls.to_json, @film.relative_path
    assert_equal CatalogBackgroundStyle.new("feudal_japan", "amber"), CatalogWorkDesign.background_style_for(@film)
    assert_nil request(@film, evidence)
    assert_equal 1, CatalogWorkDesign.count
  end

  test "unrelated setting cannot publish feudal scene even when model asks for it" do
    @film.update!(description: "A drama set in modern Buenos Aires.")
    evidence = snapshot(@film)
    @model.response = result(evidence)
    token = request(@film, evidence)
    design = CatalogWorkDesign.find_by!(reference: @ref)
    assert generate(design, token, evidence)
    assert_equal 1, @model.calls.size
    assert_equal ["neutral"], @model.calls.sole.fetch(:inventory).fetch("background_templates")
    assert_equal COVER, design.reload.published_payload.except("background")
    assert_equal CatalogBackgroundStyle.new("neutral", "amber"), CatalogWorkDesign.background_style_for(@film)
  end

  test "removing explicit setting hides previously valid scene without changing cover or calling model" do
    evidence = snapshot(@film)
    @model.response = result(evidence)
    token = request(@film, evidence)
    design = CatalogWorkDesign.find_by!(reference: @ref)
    assert generate(design, token, evidence)
    @film.update!(description: "Not set in feudal Japan: a contemporary drama.")
    assert_equal CatalogBackgroundStyle.new("neutral", "amber"), CatalogWorkDesign.background_style_for(@film)
    assert_equal 1, @model.calls.size
    assert_equal COVER, design.reload.published_payload.except("background")
  end

  test "background-only refresh of existing valid cover preserves prior pixels and variant" do
    token = CatalogWorkDesign.request(@film, locale: :es, model: @model, pilot: [@ref])
    design = CatalogWorkDesign.find_by!(reference: @ref)
    assert generate(design, token, nil)
    prior = design.reload.artifact_digest
    evidence = snapshot(@film)
    @model.response = result(evidence).merge("overview_variant" => "compact", "cover" => COVER.fetch("cover").merge("motif" => "mosaic"))
    assert generate(design.reload, request(@film, evidence), evidence)
    assert_equal 1, @renderer_count
    assert_equal prior, design.reload.artifact_digest
    assert_equal COVER, design.published_payload.except("background")
    assert_equal "amber", CatalogWorkDesign.background_style_for(@film).palette
  end

  test "stale fingerprint or invalid palette fails closed and preserves previous publication" do
    evidence = snapshot(@film)
    @model.response = result(evidence)
    design_token = request(@film, evidence)
    design = CatalogWorkDesign.find_by!(reference: @ref)
    assert generate(design, design_token, evidence)
    previous = design.reload.published_payload
    newer = snapshot(@film, digest: "b" * 64)
    token = request(@film, newer)
    @model.response = result(newer).merge("background" => { "template" => "feudal_japan", "palette" => "ocean" })
    refute generate(design.reload, token, newer)
    assert_equal previous, design.reload.published_payload
    assert_nil CatalogWorkDesign.background_style_for(@film)
    newest = snapshot(@film, digest: "c" * 64)
    token = request(@film, newest)
    before = @model.calls.size
    refute generate(design.reload, token, newest, poster: Poster.new(newer.slice("digest", "reference")))
    assert_equal before, @model.calls.size
    assert_equal "stale", design.reload.generation_error
  end

  test "poster changes while model runs never publish stale output, restored identical evidence needs no second call" do
    evidence = snapshot(@film)
    @model.response = result(evidence)
    token = request(@film, evidence)
    design = CatalogWorkDesign.find_by!(reference: @ref)
    assert generate(design, token, evidence)
    original = design.reload.published_payload
    design.update!(poster_snapshot: nil)
    assert_nil CatalogWorkDesign.background_style_for(@film)
    assert_nil request(@film, evidence)
    assert_equal CatalogBackgroundStyle.new("feudal_japan", "amber"), CatalogWorkDesign.background_style_for(@film)
    next_evidence = snapshot(@film, digest: "b" * 64)
    poster = Poster.new(next_evidence.slice("digest", "reference"))
    @model.response = -> { poster.current = evidence.slice("digest", "reference"); result(next_evidence) }
    refute generate(design.reload, request(@film, next_evidence), next_evidence, poster: poster)
    assert_equal original, design.reload.published_payload
    assert_equal "stale", design.generation_error
    assert_nil CatalogWorkDesign.background_style_for(@film)
  end

  test "same-poster metadata refresh detects changed cache and invalidates stale published style only" do
    evidence = snapshot(@film)
    @model.response = result(evidence)
    token = request(@film, evidence)
    design = CatalogWorkDesign.find_by!(reference: @ref)
    assert generate(design, token, evidence)
    prior_cover = design.reload.artifact_digest
    prior_payload = design.published_payload
    @film.update!(description: "New evidence for the same identified work")
    next_evidence = snapshot(@film)
    assert_equal evidence, next_evidence
    token = request(@film, next_evidence)
    poster = Poster.new(evidence.slice("digest", "reference"))
    assert CatalogWorkDesign.background_style_for(@film)
    @model.response = -> { poster.current = { "digest" => "b" * 64, "reference" => @ref }; result(evidence) }
    refute generate(design.reload, token, evidence, poster: poster)
    assert_nil design.reload.poster_snapshot
    assert_nil CatalogWorkDesign.background_style_for(@film)
    assert_equal prior_cover, design.artifact_digest
    assert_equal prior_payload, design.published_payload

    new_snapshot = snapshot(@film, digest: "b" * 64)
    new_token = request(@film, new_snapshot)
    refute design.invalidate_poster_snapshot(token, evidence)
    assert_equal new_token, design.reload.request_token
    assert_equal new_snapshot, design.poster_snapshot
  end

  test "invalid response and unavailable provider cannot leave stale same-poster evidence" do
    evidence = snapshot(@film)
    @model.response = result(evidence)
    token = request(@film, evidence)
    design = CatalogWorkDesign.find_by!(reference: @ref)
    assert generate(design, token, evidence)
    prior = design.reload.published_payload
    ["invalid", "unavailable"].each do |failure|
      @film.update!(description: "New #{failure} metadata")
      token = request(@film, snapshot(@film))
      poster = Poster.new(evidence.slice("digest", "reference"))
      @model.response = -> do
        poster.current = { "reference" => @ref, "digest" => "b" * 64 }
        raise CatalogWorkDesignModel::Unavailable if failure == "unavailable"
        { "invalid" => true }
      end
      refute generate(design.reload, token, evidence, poster: poster)
      assert_nil design.reload.poster_snapshot
      assert_nil CatalogWorkDesign.background_style_for(@film)
      assert_equal prior, design.published_payload
    end
  end

  test "saga shares canonical representative, different actual visible poster does not receive style" do
    member = film("Second")
    saga = CatalogSaga.create!(source_key: @film.source_key, root_path: "Fixture Saga", title: "Fixture saga")
    first = saga.members.create!(media_item: @film, role: "movie", evidence: "manual")
    saga.members.create!(media_item: member, role: "movie", evidence: "manual")
    saga.update!(manual_cover_reference: first.reference)
    evidence = snapshot(saga, poster: @film)
    @model.response = result(evidence)
    token = request(saga, evidence)
    design = CatalogWorkDesign.find_by!(reference: "saga:#{saga.id}")
    assert generate(design, token, evidence, entry: saga)
    assert_equal "amber", CatalogWorkDesign.background_style_for(saga, poster_entry: @film).palette
    assert_nil CatalogWorkDesign.background_style_for(saga, poster_entry: member)
    assert_nil design.reload.cover_path_for(saga, store: @store)
    saga.update!(manual_cover_reference: "item:#{member.id}")
    assert_nil CatalogWorkDesign.background_style_for(saga.reload, poster_entry: member)
  end

  test "saga context needs shared explicit evidence or curated summary, not agent prose" do
    other = film("Other")
    other.update!(description: "A contemporary story set in Buenos Aires.")
    saga = CatalogSaga.create!(source_key: @film.source_key, root_path: "Mixed setting", title: "Mixed setting",
      summary: "Ambientada en el Japón feudal, afirmación de un agente.")
    saga.members.create!(media_item: @film, role: "movie", evidence: "manual")
    saga.members.create!(media_item: other, role: "movie", evidence: "manual")
    assert_equal ["neutral"], CatalogBackgroundStyle.templates_for(saga)
    other.update!(description: "Set in feudal Japan, a historical tale.")
    assert_equal %w[neutral feudal_japan], CatalogBackgroundStyle.templates_for(saga.reload)
    other.update!(description: "This is not set in feudal Japan.")
    assert_equal ["neutral"], CatalogBackgroundStyle.templates_for(saga.reload)
    saga.update!(manual_summary: "Ambientada en el Japón feudal, historia de guerreros.")
    assert_equal %w[neutral feudal_japan], CatalogBackgroundStyle.templates_for(saga.reload)
  end

  test "disabled automatic flag prevents queue or call even with enabled cover provider" do
    refute CatalogBackgroundRequests.enabled?(@film, model: @model, pilot: [@ref], enabled: false)
    assert CatalogBackgroundRequests.enabled?(@film, model: @model, pilot: [@ref], enabled: true)
    assert_no_enqueued_jobs { CatalogBackgroundRequests.notify(@film) }
    evidence = snapshot(@film)
    token = request(@film, evidence)
    design = CatalogWorkDesign.find_by!(reference: @ref)
    refute generate(design, token, evidence, background_enabled: false)
    assert_empty @model.calls
    assert_equal "disabled", design.reload.generation_state
  end

  private

  def film(title)
    MediaItem.create!(source_key: MediaSource.new.key, kind: "movie", title: title, category: "Películas",
      relative_path: "#{title}.mp4", search_text: title, scan_token: "test", byte_size: 20, file_modified_at: Time.current)
  end

  def snapshot(entry, digest: "a" * 64, poster: entry)
    ref = CatalogWorkDesignInput.reference(poster)
    { "digest" => digest, "reference" => ref, "palette" => "amber", "version" => CatalogPosterPalette::VERSION,
      "identity" => CatalogWorkDesignInput.new(entry, locale: :es).poster_identity(ref) }
  end

  def result(evidence)
    COVER.merge("background" => { "template" => "feudal_japan", "palette" => evidence.fetch("palette") })
  end

  def request(entry, evidence)
    CatalogWorkDesign.request(entry, locale: :es, model: @model, pilot: [CatalogWorkDesignInput.reference(entry)], poster_snapshot: evidence)
  end

  def generate(design, token, evidence, entry: @film, poster: Poster.new(evidence&.slice("digest", "reference")), background_enabled: true)
    CatalogWorkDesignGeneration.new(design, model: @model, renderer: @renderer, store: @store,
      pilot: [CatalogWorkDesignInput.reference(entry)], poster_artwork: poster, background_enabled: background_enabled).call(token)
  end
end
