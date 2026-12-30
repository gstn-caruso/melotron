require "test_helper"
require "tmpdir"

class VideoPreviewRequestsTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "index commit queues only new or materially revised eligible files without an indexed own cover" do
    Dir.mktmpdir("video-preview-import") do |root|
      source = MediaSource.new(location: root)
      paths = [
        "Anime/Orbit/Temporada 1/S01E01.mp4",
        "Anime/Orbit/Extra/Opening 01.mp4",
        "Documentales/Clip.mp4",
        "Documentales/Own/clip.mp4",
        "Películas/Faro.mp4"
      ]
      paths.each do |relative|
        path = Pathname(root).join(relative)
        path.dirname.mkpath
        path.write("synthetic")
      end
      Pathname(root).join("Documentales/Own/clip-poster.png").binwrite("\x89PNG\r\n\x1A\n".b)
      assert_enqueued_jobs 4, only: PrepareVideoPreviewJob do
        LibraryScan.new(source).call
      end
      episode = MediaItem.in_source(source).find_by!(relative_path: paths[0])
      movie = MediaItem.in_source(source).find_by!(relative_path: paths[4])
      assert_enqueued_with(job: PrepareVideoPreviewJob, args: [source.key, episode.id, VideoPreviewRequests.revision(episode)])
      assert_enqueued_with(job: PrepareVideoPreviewJob, args: [source.key, movie.id, VideoPreviewRequests.revision(movie)])
      extra = MediaItem.in_source(source).find_by!(relative_path: paths[1])
      video = MediaItem.in_source(source).find_by!(relative_path: paths[2])
      assert_enqueued_with(job: PrepareVideoPreviewJob, args: [source.key, extra.id, VideoPreviewRequests.revision(extra)])
      assert_enqueued_with(job: PrepareVideoPreviewJob, args: [source.key, video.id, VideoPreviewRequests.revision(video)])
      assert_no_enqueued_jobs(only: PrepareVideoPreviewJob) { LibraryScan.new(source).call }
      previous = VideoPreviewRequests.revision(extra)
      Pathname(root).join(paths[1]).write("synthetic updated revision")
      assert_enqueued_jobs 1, only: PrepareVideoPreviewJob do
        LibraryScan.new(source).call
      end
      refute_equal previous, VideoPreviewRequests.revision(extra.reload)
      assert_enqueued_with(job: PrepareVideoPreviewJob, args: [source.key, extra.id, VideoPreviewRequests.revision(extra)])
      assert_no_enqueued_jobs(only: PrepareVideoPreviewJob) { LibraryScan.new(source).call }
    end
  end
  test "large changed import admits twenty decodes and durably defers only remaining changed IDs" do
    Dir.mktmpdir("video-preview-burst") do |root|
      source = MediaSource.new(location: root)
      paths = 25.times.map do |number|
        path = Pathname(root).join("Documentales/Clip#{number}.mp4")
        path.dirname.mkpath
        path.write("synthetic")
        path
      end
      assert_enqueued_jobs 20, only: PrepareVideoPreviewJob do
        assert_enqueued_jobs 1, only: ContinueVideoPreviewImportJob do
          LibraryScan.new(source).call
        end
      end
      ids = MediaItem.in_source(source).where(kind: "video").order(:id).pluck(:id)
      queued = enqueued_jobs.select { |job| job[:job] == PrepareVideoPreviewJob }.map { |job| job[:args][1] }
      assert_equal 25, ids.size
      assert_equal 20, queued.uniq.size
      assert_enqueued_with(job: ContinueVideoPreviewImportJob, args: [source.key, ids - queued, 0])
      result = VideoPreviewRequests.import_batch(source.key, ids - queued, source: source)
      assert_equal 5, result[:queued]
      assert_empty result[:remaining]
      assert_no_enqueued_jobs(only: PrepareVideoPreviewJob) { LibraryScan.new(source).call }
    end
  end

  test "plan reports per kind and does not enqueue, apply only the bounded missing current revision" do
    source = MediaSource.new
    entries = MediaItem::VIDEO_KINDS.map do |kind|
      MediaItem.create!(source_key: source.key, kind: kind, category: "Fixture", title: "Fixture #{kind}",
        relative_path: "Fixture/#{kind}.mp4", search_text: "fixture", scan_token: "test", byte_size: 1, file_modified_at: Time.current)
    end
    old = MediaFiles.new(entries.first).send(:artifact_path, "art.webp")
    FileUtils.mkdir_p(old.dirname)
    File.binwrite(old, "RIFF\x00\x00\x00\x00WEBP".b)
    assert_no_enqueued_jobs(only: PrepareVideoPreviewJob) do
      report = VideoPreviewRequests.report(source.key)
      assert_equal({ "movie" => 0, "episode" => 1, "video" => 1 }, report[:missing])
      assert_equal 0, report[:queued]
    end
    assert_enqueued_jobs 1, only: PrepareVideoPreviewJob do
      assert_equal 1, VideoPreviewRequests.report(source.key, apply: true, limit: 1)[:queued]
    end
    assert_raises(ArgumentError) { VideoPreviewRequests.report(source.key, apply: true, limit: 21) }
  ensure
    FileUtils.rm_f(old) if old
  end
end
