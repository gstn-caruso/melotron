require "test_helper"

class MediaActivityTest < ActiveSupport::TestCase
  setup do
    @profile = Profile.create!(name: "Ana")
    @track = MediaItem.create!(source_key: "source", relative_path: "artist/track.flac",
      kind: "track", category: "Música", title: "Track", search_text: "track",
      byte_size: 100, file_modified_at: Time.current, scan_token: "scan")
    MediaFileMetadata.create!(media_item: @track, **MediaFileRevision.of(@track).to_h, data: { "format" => { "duration" => "100" } })
  end

  test "returns explicit progress and listen outcomes" do
    assert_equal :ignored, record(0).status
    assert_empty @profile.media_activities
    assert_equal :progress, record(74).status

    first = record(75)
    assert_equal :listen, first.status
    assert_equal 1, first.listen_count
    assert_equal 1, record(100).listen_count
    assert_equal :progress, record(10, playback_id: "b" * 32).status
    assert @profile.media_activities.sole.completed_at?
    assert_equal 2, record(100, playback_id: "b" * 32).listen_count
  end

  test "rolls back the listen when the progress cannot be saved" do
    record(74)
    activity = @profile.media_activities.sole
    activity.update_column(:rating, 1.23)

    assert_raises(ActiveRecord::RecordInvalid) { record(100) }
    assert_empty activity.track_listens.reload
    assert_equal 74, activity.reload.position
    assert_not activity.completed?
    assert_nil activity.completed_at
  end

  private

  def record(position, playback_id: "a" * 32)
    MediaActivity.record_progress(profile: @profile, media_item: @track,
      position: position, duration: 100, completed: false, playback_id: playback_id,
      coverage: PlaybackCoverageObservation.parse({ id: playback_id, ranges: position.positive? ? [[0, position * 1000]] : [] }))
  end
end
