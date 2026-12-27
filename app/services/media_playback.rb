class MediaPlayback
  def initialize(item, files, ffmpeg: PlaybackFfmpeg.new)
    @files = files
    @ffmpeg = ffmpeg
    streams = Array(files.metadata["streams"])
    @audio_tracks = streams.select { |stream| stream["codec_type"] == "audio" }
    @default_audio = @audio_tracks.find { |stream| stream.dig("disposition", "default") == 1 } || @audio_tracks.first
    @video = streams.find { |stream| stream["codec_type"] == "video" && stream.dig("disposition", "attached_pic") != 1 }
    @formats = PlaybackFormats.new(audio_only: item.audio?, stream_type: files.stream_type, video: @video)
  end

  def audio_tracks
    @audio_tracks.map.with_index do |stream, position|
      language = stream.dig("tags", "language").to_s
      label = stream.dig("tags", "title").presence
      label ||= language.upcase if language.present? && !%w[und unk mul].include?(language.downcase)
      [stream.fetch("index"), label || I18n.t("player.audio_track", index: position + 1), stream == @default_audio]
    end
  end

  def variants(audio_index = nil)
    audio = audio_index.nil? ? @default_audio : @audio_tracks.find { |track| track["index"].to_s == audio_index }
    return [] if audio_index && !audio

    @formats.variants(audio, include_original: audio == @default_audio)
  end

  def duration
    value = Float(@files.metadata.dig("format", "duration"), exception: false)
    value if value&.finite? && value.positive?
  end

  def start_position(variant, requested)
    return requested unless requested.positive? && @video && variant.copies_video?

    source_start = Float(@files.metadata.dig("format", "start_time"), exception: false) || 0
    @ffmpeg.start_position(@files.original, @video.fetch("index"), requested, source_start)
  end

  def stream(variant, start)
    @ffmpeg.stream(@files.original, variant, start)
  end
end
