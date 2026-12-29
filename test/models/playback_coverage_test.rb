require "test_helper"

class PlaybackCoverageTest < ActiveSupport::TestCase
  setup do
    @profile = Profile.create!(name: "Coverage Test")
    @movie = media("movie")
    @track = media("track")
  end

  test "combining playback coverage returns a new value without mutating either observation" do
    first = PlaybackCoverageObservation.parse({ id: "a" * 32, ranges: [[0, 50_000]] }).verified_for(@movie, 100)
    next_part = PlaybackCoverageObservation.parse({ id: "b" * 32, ranges: [[50_000, 75_000]] }).verified_for(@movie, 100)
    saved = first.to_h
    combined = next_part.continuing_from(saved, previous_position: 50, position: 75, completed: false)
    assert combined.complete?
    refute first.complete?
    refute next_part.complete?
    assert_equal [[0, 50_000]], saved.fetch("ranges")
    assert_equal [[50_000, 75_000]], next_part.ranges
    assert_equal [[0, 75_000]], combined.ranges
  end

  test "seeking or ended alone cannot mark viewed and real distinct coverage reaches exactly three quarters" do
    report(@movie, "a", position: 100, ranges: [], ended: true)
    activity = @profile.media_activities.find_by!(media_item: @movie)
    refute activity.watched?
    report(@movie, "a", position: 99, ranges: [[80_000, 99_000]])
    refute activity.reload.watched?
    report(@movie, "a", position: 74, ranges: [[0, 56_000]])
    assert activity.reload.watched?
    assert activity.completed_at
    assert_nil activity.resume_position
    assert_equal 75_000, activity.playback_coverage.fetch("ranges").sum { |start, finish| finish - start }
  end

  test "resume incomplete session combines real coverage, replay and repeated ranges don't double count" do
    report(@track, "a", position: 50, ranges: [[0, 50_000]])
    activity = @profile.media_activities.find_by!(media_item: @track)
    refute activity.completed?
    report(@track, "b", position: 50, ranges: [])
    report(@track, "b", position: 74.999, ranges: [[50_000, 74_999]])
    refute activity.reload.completed?
    assert_empty activity.track_listens
    result = report(@track, "b", position: 75, ranges: [[50_000, 75_000]])
    assert activity.reload.completed?
    assert_equal 1, result.listen_count
    assert_equal 1, report(@track, "b", position: 100, ranges: [[50_000, 100_000]]).listen_count
    report(@track, "c", position: 40, ranges: [[0, 40_000]])
    refute activity.reload.completed?
    report(@track, "c", position: 40, ranges: [[0, 40_000], [20_000, 40_000]])
    assert_equal 1, activity.track_listens.count
    assert_equal 2, report(@track, "c", position: 75, ranges: [[0, 75_000]]).listen_count
  end

  test "actual coverage session is the listen identity regardless of client playback id or late stamp" do
    report(@track, "a", position: 75, ranges: [[0, 75_000]], playback_id: "b" * 32, sequence: 2)
    report(@track, "a", position: 90, ranges: [[0, 90_000]], playback_id: "c" * 32, sequence: 3)
    report(@track, "a", position: 85, ranges: [[0, 85_000]], playback_id: "d" * 32, sequence: 1)
    activity = @profile.media_activities.find_by!(media_item: @track)
    assert_equal ["a" * 32], activity.track_listens.pluck(:playback_id)
    assert_equal 90, activity.position
    assert_equal 3, activity.progress_sequence
  end

  test "2x coverage accepts accumulated clock rounding but cannot claim playback without measured time" do
    coverage = PlaybackCoverageObservation.parse({ id: "a" * 32, ranges: [[0, 75_000]] })
    month = Time.current.utc.to_date.beginning_of_month
    assert coverage.consistent_with?(ConsumptionObservation.new("a" * 32, { month => 37_400 }))
    refute coverage.consistent_with?(ConsumptionObservation.new("a" * 32, { month => 1_000 }))
    refute coverage.consistent_with?(ConsumptionObservation.new("a" * 32, {}))
    refute coverage.consistent_with?(ConsumptionObservation.new("b" * 32, { month => 40_000 }))
    short = PlaybackCoverageObservation.parse({ id: "a" * 32, ranges: [[0, 502]] })
    refute short.consistent_with?(ConsumptionObservation.new("a" * 32, { month => 1 }))
    edge = PlaybackCoverageObservation.parse({ id: "a" * 32, ranges: [[0, 250]] })
    assert edge.consistent_with?(ConsumptionObservation.new("a" * 32, { month => 100 }))
    refute edge.consistent_with?(ConsumptionObservation.new("a" * 32, { month => 99 }))
  end

  test "manual unwatched and stale revision require new viewing evidence" do
    report(@movie, "a", position: 75, ranges: [[0, 75_000]])
    activity = @profile.media_activities.find_by!(media_item: @movie)
    assert activity.watched?
    activity.change_watch_state!("unwatched")
    refute activity.reload.watched?
    report(@movie, "a", position: 90, ranges: [[0, 90_000]], revision: 0)
    refute activity.reload.watched?
    report(@movie, "b", position: 99, ranges: [[90_000, 99_000]], revision: 1)
    refute activity.reload.watched?
    report(@movie, "b", position: 75, ranges: [[0, 75_000]], revision: 1)
    assert activity.reload.watched?
  end

  test "audio coverage uses the trusted maximum audio stream duration when format duration is absent" do
    @track.file_metadata.update!(data: { "streams" => [{ "codec_type" => "audio", "duration" => "100" },
      { "codec_type" => "audio", "duration" => "40" }, { "codec_type" => "video", "duration" => "300" }] })
    report(@track, "a", position: 74.999, ranges: [[0, 74_999]])
    activity = @profile.media_activities.find_by!(media_item: @track)
    refute activity.completed?
    assert_equal 1, report(@track, "a", position: 75, ranges: [[0, 75_000]]).listen_count
    assert activity.reload.completed?
    @track.file_metadata.update!(data: { "streams" => [{ "codec_type" => "audio", "duration" => "N/A" }] })
    report(@track, "b", position: 100, ranges: [[0, 100_000]], ended: true)
    assert_equal 1, activity.track_listens.count
  end

  test "coverage cannot qualify against stale or unverified duration" do
    report(@movie, "a", position: 75, ranges: [[0, 75_000]], duration: 200)
    refute @profile.media_activities.find_by!(media_item: @movie).watched?
    @movie.update!(byte_size: 2)
    report(@movie, "a", position: 100, ranges: [[0, 100_000]], ended: true)
    refute @profile.media_activities.find_by!(media_item: @movie).watched?
  end

  private

  def media(kind)
    entry = MediaItem.create!(source_key: "coverage", relative_path: "#{kind}.mp4", kind: kind,
      category: "Synthetic", title: kind, search_text: kind, scan_token: "test", file_modified_at: Time.current, byte_size: 1)
    MediaFileMetadata.create!(media_item: entry, **MediaFileRevision.of(entry).to_h, data: { "format" => { "duration" => "100" } })
    entry
  end

  def report(item, session, position:, ranges:, ended: false, revision: 0, duration: 100, playback_id: session * 32, sequence: nil)
    coverage = PlaybackCoverageObservation.parse({ id: session * 32, ranges: ranges })
    MediaActivity.record_progress(profile: @profile, media_item: item, position: position, duration: duration, completed: ended,
      playback_id: playback_id, coverage: coverage, revision: revision,
      stamp: (PlaybackProgressStamp.new("e" * 32, sequence) if sequence))
  end
end
