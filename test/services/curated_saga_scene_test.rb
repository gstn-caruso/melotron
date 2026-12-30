require "test_helper"

class CuratedSagaSceneTest < ActiveSupport::TestCase
  test "curated scene is identity bound, allowlisted and does not create a Sol publication" do
    source = MediaSource.new
    saga = CatalogSaga.create!(source_key: source.key, root_path: "Fixture/Saga", title: "Synthetic group")
    2.times do |number|
      entry = MediaItem.create!(source_key: source.key, kind: "movie", category: "Películas", title: "Film #{number}",
        relative_path: "Fixture/#{number}.mp4", search_text: "film", scan_token: "test", byte_size: 1, file_modified_at: Time.current)
      saga.members.create!(media_item: entry, role: "movie", evidence: "manual", decision: "included")
    end
    scene = CuratedSagaScene.new(saga)
    row = { "identity" => scene.identity, "source_key" => source.key, "saga_id" => saga.id,
      "source" => "editorial_review", "template" => "digital_network" }
    assert_nil scene.read
    assert_raises(ArgumentError) { scene.write(row.merge("template" => "arbitrary-css")) }
    assert_raises(ArgumentError) { scene.write(row.merge("identity" => "old")) }
    assert_no_difference "CatalogWorkDesign.count" do
      assert scene.write(row)
    end
    assert_equal "digital_network", scene.read
    saga.update!(manual_title: "Different identity")
    assert_nil scene.read
  ensure
    FileUtils.rm_f(scene.send(:path)) if scene
  end
end
