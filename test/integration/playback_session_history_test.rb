require "test_helper"
require "tmpdir"

class PlaybackSessionHistoryTest < ActionDispatch::IntegrationTest
  setup do
    @previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("playback-history")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    @profile = Profile.create!(name: "My history")
    @other = Profile.create!(name: "Other history")
    @movie = entry("movie", "Repeated match")
    @track = entry("track", "Synthetic track")
    @legacy = entry("movie", "Legacy activity")
    @other_movie = entry("movie", "Private other")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @previous_source
    FileUtils.rm_rf(@root)
  end

  test "actual sessions displayed distinctly, heartbeat and month split deduplicated, legacy without duplicate" do
    travel_to Time.utc(2026, 12, 31, 23, 59, 55) do
      post_progress(@movie, "a", 10_000, month: "2026-12-01")
      post_progress(@movie, "a", 10_000, month: "2026-12-01")
    end
    travel_to Time.utc(2027, 1, 1, 0, 0, 5) do
      post_progress(@movie, "a", 5_000, month: "2027-01-01")
      post_progress(@track, "c", 7_000, month: "2027-01-01")
    end
    travel_to Time.utc(2027, 1, 1, 2) do
      post_progress(@movie, "b", 20_000, month: "2027-01-01")
      @profile.media_activities.create!(media_item: @legacy, played_at: 2.days.ago, position: 7, duration: 100)
      foreign = @other.media_activities.create!(media_item: @other_movie, played_at: Time.current, position: 9, duration: 100)
      foreign.playback_consumptions.create!(playback_id: "x" * 32, milliseconds: 1000, month: Date.current.beginning_of_month)
      get history_path
      assert_response :success
      assert_equal ["Repeated match", "Synthetic track", "Repeated match", "Legacy activity"], css_select(".history-list .history-title strong").map(&:text)
      assert_select ".history-list [data-measured-ms='15000']", count: 1
      assert_select ".history-list [data-measured-ms='20000']", count: 1
      assert_select ".history-list [data-measured-ms='7000']", count: 1
      assert_select ".history-list [data-legacy-history]", count: 1
      refute_includes response.body, "Private other"
      assert_equal 4, @profile.media_activities.joins(:playback_consumptions).count
    end
  end

  test "opening a detail and an unmeasured initial seek are not playback events" do
    get media_item_path(@movie)
    assert_response :success
    post media_activity_path(@movie), params: { position: 95, duration: 100, playback_profile_id: @profile.id,
      playback_consumption: { id: "a" * 32, months: {} } }, as: :json
    assert_response :no_content
    get history_path
    assert_select ".history-list li", count: 0
    assert_nil @profile.media_activities.find_by!(media_item: @movie).played_at
  end

  private

  def entry(kind, title)
    MediaItem.create!(source_key: @source.key, kind: kind, category: "Synthetic", title: title, search_text: title,
      relative_path: "#{title}.mp4", byte_size: 1, file_modified_at: Time.current, scan_token: "fixture")
  end

  def post_progress(item, token, milliseconds, month:)
    post media_activity_path(item), params: { position: milliseconds / 1000, duration: 100, playback_profile_id: @profile.id,
      playback_consumption: { id: token * 32, months: { month => milliseconds } } }, as: :json
    assert_response :no_content
  end
end
