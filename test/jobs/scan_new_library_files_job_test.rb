require "test_helper"
require "tmpdir"

class ScanNewLibraryFilesJobTest < ActiveJob::TestCase
  test "periodic entry point imports stable local videos and prepares real technical metadata" do
    with_source do |root, source|
      path = Pathname(root).join("Nueva.mp4")
      assert system("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=c=blue:s=64x64:r=10",
        "-t", "0.5", "-pix_fmt", "yuv420p", "-y", path.to_s, out: File::NULL, err: File::NULL)
      travel_to(Time.utc(2026, 12, 30, 5)) do
        assert_no_enqueued_jobs(only: PrepareVideoPreviewJob) { ScanNewLibraryFilesJob.perform_now }
        assert_empty MediaItem.in_source(source)
        travel 3.minutes
        assert_enqueued_jobs(1, only: PrepareVideoPreviewJob) { ScanNewLibraryFilesJob.perform_now }
        entry = MediaItem.in_source(source).sole
        assert_enqueued_with(job: PrepareVideoPreviewJob, args: [source.key, entry.id, VideoPreviewRequests.revision(entry)])
        assert entry.file_metadata.current_for?(entry)
        assert_equal "video", entry.file_metadata.data.fetch("streams").first.fetch("codec_type")
        updated = entry.updated_at
        travel 3.minutes
        assert_no_enqueued_jobs(only: PrepareVideoPreviewJob) { ScanNewLibraryFilesJob.perform_now }
        assert_equal updated, entry.reload.updated_at
        path.delete
        Dir.rmdir(root)
        travel 3.minutes
        ScanNewLibraryFilesJob.perform_now
        assert entry.reload.available?
      end
    end
  end

  test "disabled scheduler and manual reservation do not observe or publish new files" do
    with_source do |root, source|
      Pathname(root).join("Nueva.mp4").write("video")
      ENV["MELOTRON_INCREMENTAL_SCAN_ENABLED"] = "0"
      ScanNewLibraryFilesJob.perform_now
      refute Rails.root.join("storage/library-observations/#{source.key}.json").exist?
      ENV["MELOTRON_INCREMENTAL_SCAN_ENABLED"] = "1"
      LibraryRefreshRun.request!(source, enrich: false)
      ScanNewLibraryFilesJob.perform_now
      refute Rails.root.join("storage/library-observations/#{source.key}.json").exist?
      assert_empty MediaItem.in_source(source)
    end
  end

  private

  def with_source
    previous = ENV.values_at("MELOTRON_MEDIA_SOURCE", "MELOTRON_INCREMENTAL_SCAN_ENABLED")
    Dir.mktmpdir do |root|
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      ENV["MELOTRON_INCREMENTAL_SCAN_ENABLED"] = "1"
      source = MediaSource.new
      yield root, source
    ensure
      FileUtils.rm_f(Rails.root.join("storage/library-observations/#{source.key}.json"))
      FileUtils.rm_f(Rails.root.join("storage/library-observations/#{source.key}.probe.json"))
      FileUtils.rm_f(Rails.root.join("storage/library-incremental-#{source.key}.lock"))
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"], ENV["MELOTRON_INCREMENTAL_SCAN_ENABLED"] = previous
  end
end
