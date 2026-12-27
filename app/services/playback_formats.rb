class PlaybackFormats
  Encoding = Data.define(:stream, :mode)
  Variant = Data.define(:name, :mime, :codecs, :video, :audio) do
    def content_type
      codecs.empty? ? mime : %(#{mime}; codecs="#{codecs.join(',')}")
    end

    def copies_video?
      video&.mode == :copy
    end
  end

  MP4_AUDIO = { "mp3" => "mp4a.6B", "opus" => "opus", "flac" => "flac", "alac" => "alac",
    "ac3" => "ac-3", "eac3" => "ec-3" }.freeze
  WEBM_AUDIO = %w[opus vorbis].freeze
  AAC_PROFILES = { "LC" => "mp4a.40.2", "HE-AAC" => "mp4a.40.5", "HE-AACv2" => "mp4a.40.29" }.freeze
  H264_PROFILES = { "Constrained Baseline" => "42E0", "Baseline" => "4200", "Main" => "4D00", "High" => "6400" }.freeze

  def initialize(audio_only:, stream_type:, video:)
    @audio_only = audio_only
    @stream_type = stream_type
    @video = video
  end

  def variants(audio, include_original:)
    original = original_variant(audio) if include_original
    alternatives = @audio_only ? audio_variants(audio) : video_variants(audio)
    [original, *alternatives].compact
  end

  private

  def original_variant(audio)
    mime = @stream_type
    return Variant.new("original", mime, [], nil, nil) unless @video || audio

    codecs = case mime
    when "video/mp4"
      video = mp4_video_codec(@video, original: true)
      return unless video && (!audio || mp4_audio_codec(audio))
      [video, mp4_audio_codec(audio)].compact
    when "video/webm"
      video = webm_video_codec(@video)
      return unless video && (!audio || WEBM_AUDIO.include?(audio["codec_name"]))
      [video, audio&.fetch("codec_name")].compact
    when "audio/mp4"
      codec = mp4_audio_codec(audio)
      return unless codec
      [codec]
    when "audio/ogg"
      [audio&.fetch("codec_name")].compact
    when "audio/aac", "audio/flac", "audio/mpeg", "audio/wav"
      []
    else
      return
    end
    Variant.new("original", mime, codecs, nil, nil)
  end

  def audio_variants(audio)
    return [] unless audio

    [
      mp4("flac", ["flac"], audio: encode(audio, :flac)),
      mp4("aac", ["mp4a.40.2"], audio: encode(audio, :aac))
    ]
  end

  def video_variants(audio)
    return [] unless @video

    mp4_video = mp4_video_codec(@video)
    mp4_audio = mp4_audio_codec(audio)
    webm_video = webm_video_codec(@video)
    webm_audio = audio&.fetch("codec_name")
    copy_video = encode(@video, :copy)
    copy_audio = encode(audio, :copy)
    lossless_audio = encode(audio, :flac)
    aac_audio = encode(audio, :aac)
    vorbis_audio = encode(audio, :vorbis)
    copies = []
    if mp4_video && (!audio || mp4_audio)
      copies << mp4("mp4-copy", [mp4_video, mp4_audio], video: copy_video, audio: copy_audio)
    end
    if webm_video && (!audio || WEBM_AUDIO.include?(webm_audio))
      copies << webm("webm-copy", [webm_video, webm_audio], video: copy_video, audio: copy_audio)
    end
    if mp4_video && audio && !%w[flac mp4a.40.2].include?(mp4_audio)
      copies << mp4("mp4-lossless", [mp4_video, "flac"], video: copy_video, audio: lossless_audio)
    end
    if mp4_video && audio && mp4_audio != "mp4a.40.2"
      copies << mp4("mp4-video", [mp4_video, "mp4a.40.2"], video: copy_video, audio: aac_audio)
    end
    if webm_video && audio && webm_audio != "vorbis"
      copies << webm("webm-video", [webm_video, "vorbis"], video: copy_video, audio: vorbis_audio)
    end

    h264 = encode(@video, :h264)
    vp9 = encode(@video, :vp9)
    h264_codec = "avc1.640028"
    if mp4_audio && mp4_audio != "mp4a.40.2"
      copies << mp4("h264-audio", [h264_codec, mp4_audio], video: h264, audio: copy_audio)
    end
    if audio && !%w[flac mp4a.40.2].include?(mp4_audio)
      copies << mp4("h264-lossless", [h264_codec, "flac"], video: h264, audio: lossless_audio)
    end
    copies + [
      mp4("h264", [h264_codec, ("mp4a.40.2" if audio)], video: h264, audio: mp4_audio == "mp4a.40.2" ? copy_audio : aac_audio),
      webm("vp9", ["vp9", ("vorbis" if audio)], video: vp9, audio: webm_audio == "vorbis" ? copy_audio : vorbis_audio)
    ]
  end

  def encode(stream, mode)
    Encoding.new(stream, mode) if stream
  end

  def mp4(name, codecs, video: nil, audio: nil)
    mime = @audio_only ? "audio/mp4" : "video/mp4"
    Variant.new(name, mime, codecs.compact, video, audio)
  end

  def webm(name, codecs, video:, audio:)
    Variant.new(name, "video/webm", codecs.compact, video, audio)
  end

  def mp4_audio_codec(stream)
    return unless stream

    codec = stream["codec_name"]
    codec == "aac" ? AAC_PROFILES[stream["profile"]] : MP4_AUDIO[codec]
  end

  def mp4_video_codec(stream, original: false)
    return unless stream

    case stream["codec_name"]
    when "h264"
      return unless %w[yuv420p yuvj420p].include?(stream["pix_fmt"])

      profile = H264_PROFILES[stream["profile"]]
      level = stream["level"].to_i
      profile && level.positive? ? format("avc1.%s%02X", profile, level) : "avc1"
    when "hevc"
      tag = "hvc1"
      tag = "hev1" if original && stream["codec_tag_string"] == "hev1"
      level = stream["level"].to_i
      profile = { "Main" => "1.6", "Main 10" => "2.4" }[stream["profile"]]
      "#{tag}.#{profile}.L#{level}.B0" if profile && level.positive?
    when "av1", "vp9"
      webm_video_codec(stream)
    end
  end

  def webm_video_codec(stream)
    return unless stream

    depth = { "yuv420p" => 8, "yuv420p10le" => 10 }[stream["pix_fmt"]]
    case stream["codec_name"]
    when "vp8"
      "vp8"
    when "vp9"
      format("vp09.%02d.%02d.%02d", depth == 10 ? 2 : 0, stream["height"].to_i > 1080 ? 51 : 41, depth) if depth
    when "av1"
      level = stream["level"].to_i
      format("av01.0.%02dM.%02d", level.negative? ? 8 : level, depth) if depth
    end
  end
end
