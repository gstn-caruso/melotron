require "open3"

class MediaPlayback
  Variant = Data.define(:name, :mime, :codecs, :arguments) do
    def content_type
      codecs.empty? ? mime : %(#{mime}; codecs="#{codecs.join(',')}")
    end

    def copies_video?
      arguments.each_cons(2).any? { |option, value| option.in?(%w[-c:v -c]) && value == "copy" }
    end
  end

  MP4_AUDIO = { "mp3" => "mp4a.6B", "opus" => "opus", "flac" => "flac", "alac" => "alac",
    "ac3" => "ac-3", "eac3" => "ec-3" }.freeze
  WEBM_AUDIO = %w[opus vorbis].freeze
  AAC_PROFILES = { "LC" => "mp4a.40.2", "HE-AAC" => "mp4a.40.5", "HE-AACv2" => "mp4a.40.29" }.freeze
  H264_PROFILES = { "Constrained Baseline" => "42E0", "Baseline" => "4200", "Main" => "4D00", "High" => "6400" }.freeze

  def initialize(item, files)
    @item = item
    @files = files
    streams = Array(files.metadata["streams"])
    @audio_tracks = streams.select { |stream| stream["codec_type"] == "audio" }
    @default_audio = @audio_tracks.find { |stream| stream.dig("disposition", "default") == 1 } || @audio_tracks.first
    @video = streams.find { |stream| stream["codec_type"] == "video" && stream.dig("disposition", "attached_pic") != 1 }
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

    original = original_variant(audio) if audio == @default_audio
    alternatives = @item.audio? ? audio_variants(audio) : video_variants(audio)
    [original, *alternatives].compact
  end

  def duration
    value = Float(@files.metadata.dig("format", "duration"), exception: false)
    value if value&.finite? && value.positive?
  end

  def start_position(variant, requested)
    return requested unless requested.positive? && @video && variant.copies_video?

    # Copied video must start on a keyframe. Align the audio and the browser timeline to it.
    source_start = Float(@files.metadata.dig("format", "start_time"), exception: false) || 0
    output, status = Open3.capture2("ffprobe", "-v", "error", "-protocol_whitelist", "file",
      "-select_streams", @video.fetch("index").to_s, "-read_intervals", "#{requested + source_start}%+#64",
      "-show_entries", "packet=pts_time,flags", "-of", "csv=p=0", @files.original, err: File::NULL)
    return requested unless status.success?

    keyframes = output.each_line.filter_map do |line|
      time, flags = line.strip.split(",", 3)
      Float(time, exception: false) if flags&.include?("K")
    end
    previous = keyframes.select { |time| time <= requested + source_start }.max
    previous ? [previous - source_start, 0].max : requested
  end

  def stream(variant, start)
    input = @files.original
    arguments = ["ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error", "-threads", "2", "-filter_threads", "2",
      "-protocol_whitelist", "file,pipe", "-ss", start.to_s, "-i", input, *variant.arguments, "pipe:1"]

    Enumerator.new do |body|
      IO.popen(arguments, "rb", err: File::NULL) do |pipe|
        finished = false
        loop { body << pipe.readpartial(64.kilobytes) }
      rescue EOFError
        finished = true
      ensure
        # A seek or a closed tab can drop the response while FFmpeg is still writing.
        terminate(pipe.pid) unless finished
      end
    end
  end

  private

  def terminate(pid)
    Process.kill("TERM", pid)
  rescue Errno::ESRCH
    nil
  end

  def original_variant(audio)
    mime = @files.stream_type
    return Variant.new("original", mime, [], []) unless @video || audio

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
    Variant.new("original", mime, codecs, [])
  end

  def audio_variants(audio)
    return [] unless audio

    mapping = ["-map", "0:#{audio.fetch('index')}"]
    [
      mp4("flac", ["flac"], mapping + flac_options),
      mp4("aac", ["mp4a.40.2"], mapping + aac_options(audio))
    ]
  end

  def video_variants(audio)
    return [] unless @video

    mapping = ["-map", "0:#{@video.fetch('index')}"]
    mapping += ["-map", "0:#{audio.fetch('index')}"] if audio
    mp4_video = mp4_video_codec(@video)
    mp4_audio = mp4_audio_codec(audio)
    webm_video = webm_video_codec(@video)
    webm_audio = audio&.fetch("codec_name")
    copy_video = mapping + ["-c:v", "copy"]
    copy_video += ["-tag:v", "hvc1"] if @video["codec_name"] == "hevc"
    copies = []
    if mp4_video && (!audio || mp4_audio)
      copies << mp4("mp4-copy", [mp4_video, mp4_audio], copy_video + ["-c:a", "copy"])
    end
    if webm_video && (!audio || WEBM_AUDIO.include?(webm_audio))
      copies << webm("webm-copy", [webm_video, webm_audio], mapping + ["-c", "copy"])
    end
    if mp4_video && audio && !%w[flac mp4a.40.2].include?(mp4_audio)
      copies << mp4("mp4-lossless", [mp4_video, "flac"], copy_video + flac_options)
    end
    if mp4_video && audio && mp4_audio != "mp4a.40.2"
      copies << mp4("mp4-video", [mp4_video, "mp4a.40.2"], copy_video + aac_options(audio))
    end
    if webm_video && audio && webm_audio != "vorbis"
      copies << webm("webm-video", [webm_video, "vorbis"], mapping + ["-c:v", "copy"] + vorbis_options(audio))
    end

    h264 = ["-c:v", "libx264", "-profile:v", "high", "-preset", "fast", "-crf", "17", "-threads:v", "4",
      "-tune", "zerolatency", "-force_key_frames", "expr:gte(t,n_forced*2)"]
    vp9 = ["-c:v", "libvpx-vp9", "-deadline", "good", "-cpu-used", "4", "-row-mt", "1",
      "-crf", "19", "-b:v", "0", "-threads:v", "4"]
    aac = mp4_audio == "mp4a.40.2" ? ["-c:a", "copy"] : aac_options(audio)
    vorbis = webm_audio == "vorbis" ? ["-c:a", "copy"] : vorbis_options(audio)
    h264 = mapping + h264 + video_filters
    h264_codec = "avc1.640028"
    if mp4_audio && mp4_audio != "mp4a.40.2"
      copies << mp4("h264-audio", [h264_codec, mp4_audio], h264 + ["-c:a", "copy"])
    end
    if audio && !%w[flac mp4a.40.2].include?(mp4_audio)
      copies << mp4("h264-lossless", [h264_codec, "flac"], h264 + flac_options)
    end
    copies + [
      mp4("h264", [h264_codec, ("mp4a.40.2" if audio)], h264 + aac),
      webm("vp9", ["vp9", ("vorbis" if audio)], mapping + vp9 + video_filters + vorbis)
    ]
  end

  def mp4(name, codecs, arguments)
    mime = @item.audio? ? "audio/mp4" : "video/mp4"
    output = ["-strict", "experimental", "-movflags", "+empty_moov+default_base_moof",
      "-frag_duration", "1000000", "-f", "mp4"]
    Variant.new(name, mime, codecs.compact, arguments + output)
  end

  def webm(name, codecs, arguments)
    Variant.new(name, "video/webm", codecs.compact,
      arguments + ["-live", "1", "-cluster_time_limit", "1000", "-f", "webm"])
  end

  def flac_options
    ["-c:a", "flac", "-sample_fmt", "s32"]
  end

  def aac_options(audio)
    return [] unless audio

    channels = audio["channels"].to_i.clamp(1, 6)
    bitrate = { 1 => "160k", 2 => "320k" }.fetch(channels, "512k")
    ["-c:a", "aac", "-profile:a", "aac_low", "-b:a", bitrate, "-ac", channels.to_s]
  end

  def vorbis_options(audio)
    return [] unless audio

    channels = audio["channels"].to_i.clamp(1, 8)
    ["-c:a", "libvorbis", "-q:a", "8", "-ac", channels.to_s]
  end

  def video_filters
    filters = ["scale=ceil(iw/2)*2:ceil(ih/2)*2"]
    if %w[smpte2084 arib-std-b67].include?(@video["color_transfer"])
      linear = ["t=linear", "npl=100"]
      linear += ["pin=bt2020", "p=bt2020"] if @video["color_primaries"].nil?
      linear << "min=2020_ncl" if @video["color_space"].nil?
      filters.unshift("zscale=#{linear.join(':')}", "format=gbrpf32le", "zscale=p=bt709",
        "tonemap=tonemap=mobius:desat=2", "zscale=t=bt709:m=bt709:r=limited")
    end
    ["-vf", filters.join(","), "-pix_fmt", "yuv420p"]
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
