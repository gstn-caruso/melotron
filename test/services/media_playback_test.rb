require "test_helper"

class MediaPlaybackTest < ActiveSupport::TestCase
  Item = Data.define(:audio?)
  Files = Data.define(:stream_type, :metadata)

  test "preserves the preference order and codecs for h264 video with alternative audio" do
    playback = MediaPlayback.new(Item.new(false), Files.new("video/mp4", {
      "streams" => [
        { "index" => 0, "codec_type" => "video", "codec_name" => "h264", "profile" => "High", "level" => 40, "pix_fmt" => "yuv420p" },
        { "index" => 1, "codec_type" => "audio", "codec_name" => "aac", "profile" => "LC", "channels" => 2, "disposition" => { "default" => 1 } },
        { "index" => 2, "codec_type" => "audio", "codec_name" => "ac3", "channels" => 6, "tags" => { "title" => "Doblaje" } }
      ]
    }))

    assert_equal [true, false], playback.audio_tracks.map(&:last)
    assert_equal %w[original mp4-copy h264 vp9], playback.variants.map(&:name)
    assert_equal %w[mp4-copy mp4-lossless mp4-video h264-audio h264-lossless h264 vp9], playback.variants("2").map(&:name)
    assert_equal [
      'video/mp4; codecs="avc1.640028,ac-3"',
      'video/mp4; codecs="avc1.640028,flac"',
      'video/mp4; codecs="avc1.640028,mp4a.40.2"'
    ], playback.variants("2").first(3).map(&:content_type)
    assert_equal [true, true, true, false, false, false, false], playback.variants("2").map(&:copies_video?)
    assert_empty playback.variants("99")
  end

  test "prefers the original lossless audio and keeps cover images out of video selection" do
    playback = MediaPlayback.new(Item.new(true), Files.new("audio/flac", {
      "streams" => [
        { "index" => 0, "codec_type" => "audio", "codec_name" => "flac", "channels" => 2 },
        { "index" => 1, "codec_type" => "video", "codec_name" => "mjpeg", "disposition" => { "attached_pic" => 1 } }
      ]
    }))

    assert_equal %w[original flac aac], playback.variants.map(&:name)
    assert_equal ['audio/flac', 'audio/mp4; codecs="flac"', 'audio/mp4; codecs="mp4a.40.2"'], playback.variants.map(&:content_type)
    assert_equal [false, false, false], playback.variants.map(&:copies_video?)
  end

  test "preserves webm copy and video conversion candidates and their order" do
    playback = MediaPlayback.new(Item.new(false), Files.new("video/webm", {
      "streams" => [
        { "index" => 0, "codec_type" => "video", "codec_name" => "vp9", "pix_fmt" => "yuv420p10le", "height" => 2160 },
        { "index" => 1, "codec_type" => "audio", "codec_name" => "opus", "channels" => 2 }
      ]
    }))
    assert_equal %w[original mp4-copy webm-copy mp4-lossless mp4-video webm-video h264-audio h264-lossless h264 vp9], playback.variants.map(&:name)
    assert_equal 'video/webm; codecs="vp09.02.51.10,opus"', playback.variants.first.content_type
    assert_equal [false, true, true, true, true, true, false, false, false, false], playback.variants.map(&:copies_video?)
  end
end
