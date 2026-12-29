require "test_helper"
require "digest"

class CatalogWorkDesignCoversTest < ActionDispatch::IntegrationTest
  setup do
    @source = MediaSource.new
    @profile = Profile.create!(name: "Fixture A")
    @other = Profile.create!(name: "Fixture B")
    @entry = MediaItem.create!(source_key: @source.key, kind: "movie", title: "Fixture film", year: 2001,
      category: "Películas", relative_path: "Películas/Fixture.mp4", search_text: "fixture", byte_size: 100,
      file_modified_at: Time.current, scan_token: "test")
    input = CatalogWorkDesignInput.new(@entry, locale: :es)
    bytes = ("\x89PNG\r\n\x1A\n".b + [13].pack("N") + "IHDR" + [600, 900].pack("NN")).freeze
    artifact = Data.define(:bytes, :width, :height, :content_type).new(bytes, 600, 900, "image/png")
    @digest = CatalogWorkDesignArtifact.new.store(artifact)
    @path = CatalogWorkDesignArtifact.new.path(@digest)
    @design = CatalogWorkDesign.create!(source_key: @source.key, reference: input.reference, locale: "es",
      identity_digest: input.identity_digest, input_signature: input.signature, generation_state: "completed",
      published_identity_digest: input.identity_digest, published_signature: input.signature,
      published_payload: { "overview_variant" => "editorial", "cover" => { "palette" => "mono", "motif" => "waves", "typography" => "classic" } },
      published_model: CatalogWorkDesignModel::MODEL, artifact_digest: @digest, generated_at: Time.current)
  end

  teardown do
    FileUtils.rm_f(@path) if @path
  end

  test "requires a valid profile and both valid profiles share the authorized artwork without mutation" do
    url = catalog_work_design_cover_path(@design)
    get url
    assert_redirected_to sign_in_path
    [@profile, @other].each do |profile|
      post sign_in_path, params: { profile_id: profile.id }
      assert_no_enqueued_jobs do
        get url
      end
      assert_response :success
      assert_equal "image/png", response.media_type
      assert_equal File.binread(@path), response.body.b
      assert_includes response.headers["Cache-Control"], "no-store"
    end
  end

  test "rejects a different source, stale identity, manual override and tampered artifact even with direct URL" do
    post sign_in_path, params: { profile_id: @profile.id }
    url = catalog_work_design_cover_path(@design)
    @design.update!(source_key: "another-source")
    get url
    assert_response :not_found
    @design.update!(source_key: @source.key)
    @entry.store_manual_metadata!({ "artwork" => "b" * 64 })
    get url
    assert_response :not_found
    @entry.store_manual_metadata!({})
    File.binwrite(@path, File.binread(@path) + "tampered")
    get url
    assert_response :not_found
    @entry.update!(byte_size: 345)
    get url
    assert_response :not_found
    @entry.update!(available: false)
    get url
    assert_response :not_found
  end
end
