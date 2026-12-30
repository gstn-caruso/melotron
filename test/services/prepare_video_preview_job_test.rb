require "test_helper"
require "tmpdir"

class PrepareVideoPreviewJobTest < ActiveSupport::TestCase
  test "current missing video prewarms once; stale, foreign or existing own artwork do not decode" do
    previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("preview-job") do |root|
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      source = MediaSource.new
      path = Pathname(root).join("Documentales/Fixture.mp4")
      path.dirname.mkpath
      assert system("ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=s=96x54:d=1:r=10",
        "-an", "-c:v", "mpeg4", path.to_s)
      stat = path.stat
      video = MediaItem.create!(source_key: source.key, kind: "video", category: "Documentales", title: "Fixture",
        relative_path: "Documentales/Fixture.mp4", byte_size: stat.size, file_modified_at: stat.mtime.floor(6), search_text: "fixture", scan_token: "test")
      revision = VideoPreviewRequests.revision(video)
      files = MediaFiles.new(video, source)
      cache = files.send(:artifact_path, MediaFiles::EXTRA_FRAME_CACHE)
      assert_nil PrepareVideoPreviewJob.perform_now("wrong-source", video.id, revision)
      assert_nil PrepareVideoPreviewJob.perform_now(source.key, video.id, "stale")
      refute cache.exist?
      assert_equal cache, PrepareVideoPreviewJob.perform_now(source.key, video.id, revision)
      fingerprint = [cache.stat.mtime, cache.size]
      assert_nil PrepareVideoPreviewJob.perform_now(source.key, video.id, revision)
      assert_equal fingerprint, [cache.stat.mtime, cache.size]

      cover = path.dirname.join("Fixture-poster.png")
      cover.binwrite("\x89PNG\r\n\x1A\n".b)
      video.update!(artwork_path: "Documentales/Fixture-poster.png")
      FileUtils.rm_f(cache)
      assert_nil PrepareVideoPreviewJob.perform_now(source.key, video.id, revision)
      refute cache.exist?
      assert_equal stat.mtime, path.mtime
      assert_equal stat.size, path.size
    ensure
      FileUtils.rm_f([cache, "#{cache}.lock"]) if cache
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = previous_source
  end
end
