require "open3"

class PlaybackFfmpeg
  def initialize(capture: Open3, io: IO, process: Process)
    @capture = capture
    @io = io
    @process = process
  end

  def start_position(input, video_index, requested, source_start)
    # Copied video must start on a keyframe. Align the audio and the browser timeline to it.
    output, status = @capture.capture2("ffprobe", "-v", "error", "-protocol_whitelist", "file",
      "-select_streams", video_index.to_s, "-read_intervals", "#{requested + source_start}%+#64",
      "-show_entries", "packet=pts_time,flags", "-of", "csv=p=0", input, err: File::NULL)
    return requested unless status.success?

    keyframes = output.each_line.filter_map do |line|
      time, flags = line.strip.split(",", 3)
      Float(time, exception: false) if flags&.include?("K")
    end
    previous = keyframes.select { |time| time <= requested + source_start }.max
    previous ? [previous - source_start, 0].max : requested
  end

  def stream(input, variant, start)
    arguments = ["ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error", "-threads", "2", "-filter_threads", "2",
      "-protocol_whitelist", "file,pipe", "-ss", start.to_s, "-i", input, *encoding_arguments(variant), "pipe:1"]

    Enumerator.new do |body|
      @io.popen(arguments, "rb", err: File::NULL) do |pipe|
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

  def encoding_arguments(variant)
    mapping = [variant.video, variant.audio].compact.flat_map { |encoding| ["-map", "0:#{encoding.stream.fetch('index')}"] }
    webm = variant.mime == "video/webm"
    options = if webm && variant.copies_video? && (variant.audio.nil? || variant.audio.mode == :copy)
      ["-c", "copy"]
    else
      video_options(variant.video, webm: webm) + audio_options(variant.audio)
    end
    mapping + options + container_options(webm: webm)
  end

  def video_options(encoding, webm:)
    return [] unless encoding

    case encoding.mode
    when :copy
      options = ["-c:v", "copy"]
      options += ["-tag:v", "hvc1"] if !webm && encoding.stream["codec_name"] == "hevc"
      options
    when :h264
      ["-c:v", "libx264", "-profile:v", "high", "-preset", "fast", "-crf", "17", "-threads:v", "4",
        "-tune", "zerolatency", "-force_key_frames", "expr:gte(t,n_forced*2)"] + video_filters(encoding.stream)
    when :vp9
      ["-c:v", "libvpx-vp9", "-deadline", "good", "-cpu-used", "4", "-row-mt", "1",
        "-crf", "19", "-b:v", "0", "-threads:v", "4"] + video_filters(encoding.stream)
    end
  end

  def audio_options(encoding)
    return [] unless encoding

    case encoding.mode
    when :copy then ["-c:a", "copy"]
    when :flac then flac_options
    when :aac then aac_options(encoding.stream)
    when :vorbis then vorbis_options(encoding.stream)
    end
  end

  def container_options(webm:)
    if webm
      ["-live", "1", "-cluster_time_limit", "1000", "-f", "webm"]
    else
      ["-strict", "experimental", "-movflags", "+empty_moov+default_base_moof",
        "-frag_duration", "1000000", "-f", "mp4"]
    end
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

  def video_filters(video)
    filters = ["scale=ceil(iw/2)*2:ceil(ih/2)*2"]
    if %w[smpte2084 arib-std-b67].include?(video["color_transfer"])
      linear = ["t=linear", "npl=100"]
      linear += ["pin=bt2020", "p=bt2020"] if video["color_primaries"].nil?
      linear << "min=2020_ncl" if video["color_space"].nil?
      filters.unshift("zscale=#{linear.join(':')}", "format=gbrpf32le", "zscale=p=bt709",
        "tonemap=tonemap=mobius:desat=2", "zscale=t=bt709:m=bt709:r=limited")
    end
    ["-vf", filters.join(","), "-pix_fmt", "yuv420p"]
  end

  def terminate(pid)
    @process.kill("TERM", pid)
  rescue Errno::ESRCH
    nil
  end
end
