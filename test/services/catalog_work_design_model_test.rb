require "test_helper"
require "tmpdir"

class CatalogWorkDesignModelTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  VALID = { "overview_variant" => "editorial", "cover" => { "palette" => "dusk", "motif" => "orbit", "typography" => "classic" } }.freeze
  Transport = Struct.new(:calls, :result) do
    def generate(envelope)
      calls << envelope
      result
    end
  end

  setup do
    @entry = MediaItem.create!(source_key: MediaSource.new.key, kind: "movie", title: "Synthetic film", year: 2001,
      category: "Películas", relative_path: "Películas/Synthetic.mp4", search_text: "synthetic", byte_size: 100,
      file_modified_at: Time.current, scan_token: "test")
    @ref = "item:#{@entry.id}"
    @transport = Transport.new([], VALID)
  end

  test "disabled and invalid configuration abstain without transport or queue" do
    [model(enabled: false), model(path: "relative"), model(pilot: []),
      model(pilot: [@ref, "item:2", "item:3", "item:4"]), model(pilot: [@ref, @ref])].each do |adapter|
      refute adapter.enabled?
      assert_no_enqueued_jobs { assert_nil CatalogWorkDesign.request(@entry, locale: :es, model: adapter, pilot: [@ref]) }
    end
    assert_raises(CatalogWorkDesignModel::Unavailable) { model(pilot: ["item:99999"]).generate(reference: @ref, locale: "es", inventory: input.inventory) }
    assert_empty @transport.calls
  end

  test "authorized request through persisted design uses strict envelope and local renderer" do
    @entry.rate_by(Profile.create!(name: "private-profile"), 8)
    adapter = model
    token = CatalogWorkDesign.request(@entry, locale: :es, model: adapter, pilot: [@ref])
    design = CatalogWorkDesign.find_by!(reference: @ref)
    Dir.mktmpdir do |dir|
      store = CatalogWorkDesignArtifact.new(root: dir)
      assert CatalogWorkDesignGeneration.new(design, model: adapter, store: store, pilot: [@ref]).call(token)
      assert_equal VALID, design.reload.published_payload
      assert_equal "gpt-6.2-sol", design.published_model
      assert store.path(design.artifact_digest, kind: "movie")
    end
    assert_equal [{ "version" => 1, "kind" => "work_design", "locale" => "es", "reference" => @ref, "inventory" => input.inventory }], @transport.calls
    refute_includes @transport.calls.to_json, "private-profile"
    refute_includes @transport.calls.to_json, @entry.relative_path
  end

  test "invalid result cannot reach renderer" do
    @transport.result = VALID.merge("url" => "http://invalid.test")
    adapter = model
    token = CatalogWorkDesign.request(@entry, locale: :es, model: adapter, pilot: [@ref])
    design = CatalogWorkDesign.find_by!(reference: @ref)
    renderer = ->(**) { flunk "renderer must not run" }
    refute CatalogWorkDesignGeneration.new(design, model: adapter, renderer: renderer, pilot: [@ref]).call(token)
    assert_equal "failed", design.reload.generation_state
    assert_nil design.published_payload
  end

  private

  def model(path: "/tmp/synthetic.sock", enabled: true, pilot: [@ref])
    CatalogWorkDesignModel.new(path: path, enabled: enabled, pilot: pilot, transport: @transport)
  end

  def input = CatalogWorkDesignInput.new(@entry.reload, locale: :es)
end
