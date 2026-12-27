require "test_helper"
require "tmpdir"

class MediaArtworkRecoveryTest < ActionDispatch::IntegrationTest
  test "serves a recovered image even when an old extraction failure left a negative cache marker" do
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir do |root|
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      source = MediaSource.new
      video = Pathname(root).join("Faro.mkv")
      assert system("ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "color=s=32x32:d=1",
        "-c:v", "libvpx", "-threads", "1", video.to_s)
      LibraryScan.new(source).call
      item = MediaItem.in_source(source).sole
      artwork = MediaFiles.new(item, source).artwork
      assert artwork&.file?
      artwork.delete
      old_marker = artwork.dirname.join(artwork.basename.to_s.sub(/-art\.webp\z/, "-no-art"))
      old_marker.write("")

      post sign_in_path, params: { profile_id: Profile.create!(name: "Julia").id }
      get media_art_path(item)
      assert_response :success
      assert_equal "image/webp", response.media_type
      assert_equal "RIFF", response.body.byteslice(0, 4)
      assert_equal "WEBP", response.body.byteslice(8, 4)
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
  end
end
