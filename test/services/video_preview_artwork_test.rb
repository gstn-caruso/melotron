require "test_helper"
require "tmpdir"

class VideoPreviewArtworkTest < ActiveSupport::TestCase
  test "an existing useful extra frame yields to individual indexed artwork and a manual cover, never a shared directory poster" do
    Dir.mktmpdir("preview-own-art") do |root|
      source = MediaSource.new(location: root)
      dir = Pathname(root).join("Anime/Fixture/Extra")
      dir.mkpath
      item = MediaItem.create!(source_key: source.key, kind: "episode", category: "Anime", title: "Opening",
        relative_path: "Anime/Fixture/Extra/Opening.mp4", search_text: "opening", scan_token: "test", byte_size: 1, file_modified_at: Time.current)
      frame = MediaFiles.new(item, source).send(:artifact_path, MediaFiles::EXTRA_FRAME_CACHE)
      FileUtils.mkdir_p(frame.dirname)
      File.binwrite(frame, "RIFF\x00\x00\x00\x00WEBP".b)
      artwork = VideoPreviewArtwork.new(item, source: source, extra: true)
      assert_equal frame, artwork.path
      refute artwork.frame_needed?

      shared = dir.join("poster.png")
      shared.binwrite("\x89PNG\r\n\x1A\n".b)
      item.update!(artwork_path: "Anime/Fixture/Extra/poster.png")
      assert_equal frame, artwork.path

      own = dir.join("Opening-poster.png")
      own.binwrite("\x89PNG\r\n\x1A\n".b)
      item.update!(artwork_path: "Anime/Fixture/Extra/Opening-poster.png")
      assert_equal own.to_s, artwork.path
      refute artwork.frame_needed?

      digest = Digest::SHA256.hexdigest("synthetic-manual-cover")
      manual = ManualArtwork.directory(item).join("#{digest}.webp")
      manual.dirname.mkpath
      manual.binwrite("RIFF\x00\x00\x00\x00WEBP".b)
      item.update!(manual_metadata: { "artwork" => digest })
      assert_equal manual, artwork.path
      FileUtils.rm_f(manual)
      assert_equal own.to_s, artwork.path
      FileUtils.rm_f(own)
      assert_equal frame, artwork.path
    ensure
      FileUtils.rm_f([frame, manual].compact)
    end
  end
end
