require "test_helper"

class EpisodePreviewBackfillTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "finite episode cursor queues only the bounded missing range, ignores movies and later imports" do
    source = MediaSource.new
    create = lambda do |kind, number|
      MediaItem.create!(source_key: source.key, kind: kind, category: "Fixture", title: "Fixture #{number}",
        relative_path: "Fixture/#{number}.mp4", search_text: "fixture", scan_token: "test", byte_size: 1, file_modified_at: Time.current)
    end
    first, cached, third, last = 4.times.map { |number| create.call("episode", number) }
    movie = create.call("movie", 4)
    upper = last.id
    later = create.call("episode", 5)
    frame = MediaFiles.new(cached, source).send(:artifact_path, MediaFiles::EXTRA_FRAME_CACHE)
    FileUtils.mkdir_p(frame.dirname)
    File.binwrite(frame, "RIFF\x00\x00\x00\x00WEBP".b)

    result = nil
    assert_enqueued_jobs 2, only: PrepareVideoPreviewJob do
      result = VideoPreviewRequests.backfill_batch(source.key, cursor: 0, upper: upper, limit: 2)
    end
    assert_equal third.id, result[:cursor]
    assert_equal 2, result[:queued]
    assert_enqueued_with(job: PrepareVideoPreviewJob, args: [source.key, first.id, VideoPreviewRequests.revision(first)])
    assert_enqueued_with(job: PrepareVideoPreviewJob, args: [source.key, third.id, VideoPreviewRequests.revision(third)])
    assert_enqueued_jobs 1, only: PrepareVideoPreviewJob do
      result = VideoPreviewRequests.backfill_batch(source.key, cursor: result[:cursor], upper: upper, limit: 2)
    end
    assert_nil result[:cursor]
    assert_enqueued_with(job: PrepareVideoPreviewJob, args: [source.key, last.id, VideoPreviewRequests.revision(last)])
    queued_ids = enqueued_jobs.select { |job| job[:job] == PrepareVideoPreviewJob }.map { |job| job[:args][1] }
    assert_equal [first.id, third.id, last.id], queued_ids
    refute_includes queued_ids, movie.id
    refute_includes queued_ids, later.id
  ensure
    FileUtils.rm_f(frame) if frame
  end

  test "failed enqueue holds cursor and persists a bounded retry instead of skipping an episode" do
    source = MediaSource.new
    entry = MediaItem.create!(source_key: source.key, kind: "episode", category: "Fixture", title: "Chapter",
      relative_path: "Fixture/chapter.mp4", search_text: "fixture", scan_token: "test", byte_size: 1, file_modified_at: Time.current)
    abort_enqueue = -> { throw :abort }
    PrepareVideoPreviewJob.set_callback(:enqueue, :before, abort_enqueue)
    result = VideoPreviewRequests.backfill_batch(source.key, cursor: 0, upper: entry.id, limit: 2)
    assert_equal({ cursor: 0, queued: 0, waiting: true }, result)
    assert_enqueued_with(job: BackfillEpisodePreviewsJob, args: [source.key, 0, entry.id, 2, nil, 1]) do
      BackfillEpisodePreviewsJob.perform_now(source.key, 0, entry.id, 2, nil, 0)
    end
    assert_raises(ActiveJob::EnqueueError) do
      BackfillEpisodePreviewsJob.perform_now(source.key, 0, entry.id, 2, nil, BackfillEpisodePreviewsJob::MAX_IDLE_CHECKS - 1)
    end
    assert_no_enqueued_jobs(only: PrepareVideoPreviewJob)
    PrepareVideoPreviewJob.skip_callback(:enqueue, :before, abort_enqueue)
    abort_enqueue = nil
    assert_enqueued_jobs 1, only: PrepareVideoPreviewJob do
      BackfillEpisodePreviewsJob.perform_now(source.key, 0, entry.id, 2, nil, 1)
    end
  ensure
    PrepareVideoPreviewJob.skip_callback(:enqueue, :before, abort_enqueue) if abort_enqueue
  end

  test "coordinator persists the cutoff and schedules a continuation only when needed" do
    source = MediaSource.new
    entries = 3.times.map do |number|
      MediaItem.create!(source_key: source.key, kind: "episode", category: "Fixture", title: "Chapter #{number}",
        relative_path: "Fixture/chapter#{number}.mp4", search_text: "fixture", scan_token: "test", byte_size: 1, file_modified_at: Time.current)
    end
    assert_enqueued_with(job: BackfillEpisodePreviewsJob, args: [source.key, 0, entries.last.id, 2, nil, 0]) do
      assert VideoPreviewRequests.start_episode_backfill(source.key, limit: 2)
    end
    assert_enqueued_with(job: BackfillEpisodePreviewsJob, args: [source.key, entries.second.id, entries.last.id, 2, nil, 0]) do
      BackfillEpisodePreviewsJob.perform_now(source.key, 0, entries.last.id, 2, nil, 0)
    end
    assert_no_enqueued_jobs(only: BackfillEpisodePreviewsJob) do
      BackfillEpisodePreviewsJob.perform_now(source.key, entries.second.id, entries.last.id, 2, nil, 0)
    end
    assert_no_enqueued_jobs do
      BackfillEpisodePreviewsJob.perform_now("foreign", 0, entries.last.id, 2, nil, 0)
    end
  end
end
