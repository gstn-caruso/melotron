require "test_helper"
require "tmpdir"

class SeriesEditorialSynopsisTest < ActionDispatch::IntegrationTest
  test "series page renders an already-persisted synthetic synopsis, manual first and no live request" do
    old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("series-editorial-synopsis") do |dir|
      ENV["MELOTRON_MEDIA_SOURCE"] = dir
      series = MediaCollection.create!(source_key: MediaSource.new.key, kind: "series", title: "Synthetic title",
        relative_path: "Synthetic", category: "Series", search_text: "synthetic", scan_token: "test",
        description: "Una familia de exploradores busca una nueva isla para establecer su hogar y conocer sus tradiciones.")
      profile = Profile.create!(name: "Synthetic")
      input = SeriesSynopsis.new(series)
      assert input.publish("Una familia de exploradores busca un hogar en una isla remota.", expected_signature: input.signature)
      post sign_in_path, params: { profile_id: profile.id }
      assert_no_enqueued_jobs do
        get media_collection_path(series)
        assert_response :success
        assert_select ".detail-description", text: "Una familia de exploradores busca un hogar en una isla remota."
      end
      series.update!(manual_metadata: { "synopsis" => "Manual description" })
      get media_collection_path(series)
      assert_response :success
      assert_select ".detail-description", text: "Manual description"
      assert_select ".detail-description", text: "Una familia de exploradores busca un hogar en una isla remota.", count: 0
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = old_source
  end
end
