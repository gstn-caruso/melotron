require "digest"
require "fileutils"
require "json"
require "open3"
require "securerandom"

class MediaFiles
  class ConversionError < StandardError; end

  DIRECT = %w[.mp3 .flac .wav .ogg .opus .webm .ogv .aac].freeze
  MP4 = %w[.mp4 .mov .m4v .m4a].freeze
  H264_PIXELS = %w[yuv420p yuvj420p].freeze
  TEXT_SUBTITLES = %w[subrip ass ssa webvtt mov_text text].freeze
  CACHE_VERSION = 1

  def initialize(item, source = MediaSource.new)
    @item = item
    @source = source
  end

  def original
    @original ||= @source.file(@item.relative_path)
  end

  def direct?
    return true if DIRECT.include?(@item.extension)
    return false unless MP4.include?(@item.extension) && formats.include?("mp4")

    audio_codecs = streams("audio").map { |stream| stream["codec_name"] }
    video = streams("video").reject { |stream| stream.dig("disposition", "attached_pic") == 1 }.first
    return audio_codecs.present? && (audio_codecs - %w[aac mp3]).empty? if @item.audio?
    compatible_h264?(video) && (audio_codecs - %w[aac mp3]).empty?
  end

  def playback
    return artifact_path("play#{output_extension}") if ready?
    return original if direct?

    raise ConversionError, I18n.t("messages.preparation_needed")
  end

  def ready?
    File.file?(artifact_path("play#{output_extension}"))
  end

  def status
    return "ready" if ready?
    return "failed" if File.file?(artifact_path("failed"))

    "waiting"
  end

  def retry!
    FileUtils.rm_f(artifact_path("failed"))
  end

  def prepare
    build("play#{output_extension}", wait: false) do |target|
      primary_audio = streams("audio").find { |stream| stream.dig("disposition", "default") == 1 }
      audio_input = primary_audio ? "0:#{primary_audio.fetch('index')}" : "0:a:0?"
      audio = ["-map", audio_input, "-c:a", "aac", "-b:a", "192k"]
      arguments = if @item.audio?
        ["-vn", *audio]
      else
        video = streams("video").find { |stream| stream.dig("disposition", "attached_pic") != 1 }
        encoding = if compatible_h264?(video)
          ["-c:v", "copy"]
        else
          ["-c:v", "libx264", "-preset", "veryfast", "-crf", "22", "-pix_fmt", "yuv420p", "-threads", "2"]
        end
        ["-map", "0:V:0", *encoding, *audio]
      end
      ffmpeg("-i", original, *arguments, "-sn", "-movflags", "+faststart", target)
    end
  rescue ConversionError, MediaSource::Unavailable
    FileUtils.touch(artifact_path("failed"))
  end

  def artwork(backdrop: false)
    if !backdrop && @item.artwork_path.present?
      begin
        return @source.file(@item.artwork_path)
      rescue MediaSource::Unavailable
        # The sidecar may have disappeared since the last scan.
      end
    end
    name = backdrop && !@item.audio? ? "backdrop" : "art"
    return if File.exist?(artifact_path("no-#{name}"))

    build("#{name}.webp") do |target|
      filters = ["-frames:v", "1", "-vf", "scale='min(1080,iw)':-2", "-c:v", "libwebp", "-quality", "83"]
      if @item.audio?
        ffmpeg("-i", original, "-map", "0:v:0", *filters, target)
      else
        begin
          ffmpeg("-ss", backdrop ? "120" : "30", "-i", original, "-map", "0:V:0", *filters, target)
        rescue ConversionError
          ffmpeg("-i", original, "-map", "0:V:0", *filters, target)
        end
      end
    end
  rescue ConversionError
    FileUtils.touch(artifact_path("no-#{name}"))
    nil
  end

  def subtitle_tracks
    external = @item.subtitles.each_index.map { |index| ["file-#{index}", @item.subtitle_label(index)] }
    embedded = streams("subtitle").filter_map.with_index do |stream, index|
      next unless TEXT_SUBTITLES.include?(stream["codec_name"])

      language = stream.dig("tags", "language")
      label = stream.dig("tags", "title").presence || MediaItem.subtitle_language(language, external.size + index)
      ["stream-#{stream.fetch("index")}", label]
    end
    external + embedded
  end

  def subtitle(key)
    return unless subtitle_tracks.any? { |id, _| id == key }

    type, index = key.split("-")
    if type == "file"
      input = @source.file(@item.subtitles.fetch(index.to_i))
      return input if File.extname(input).downcase == ".vtt"
    end

    build("#{key}.vtt") do |target|
      if input
        begin
          ffmpeg("-i", input, "-c:s", "webvtt", target)
        rescue ConversionError
          ffmpeg("-sub_charenc", "windows-1252", "-i", input, "-c:s", "webvtt", target)
        end
      else
        ffmpeg("-i", original, "-map", "0:#{index}", "-c:s", "webvtt", target)
      end
    end
  end

  private

  def output_extension
    @item.audio? ? ".m4a" : ".mp4"
  end

  def compatible_h264?(stream)
    stream && stream["codec_name"] == "h264" && H264_PIXELS.include?(stream["pix_fmt"])
  end

  def streams(type)
    Array(probe["streams"]).select { |stream| stream["codec_type"] == type }
  end

  def formats
    probe.dig("format", "format_name").to_s.split(",")
  end

  def probe
    @probe ||= begin
      json_path = build("probe-v2.json") do |target|
        output, status = Open3.capture2("ffprobe", "-v", "error", "-protocol_whitelist", "file",
          "-probesize", "5000000", "-analyzeduration", "5000000", "-show_streams", "-show_format", "-of", "json", original)
        raise ConversionError unless status.success?

        File.write(target, output)
      end
      JSON.parse(File.read(json_path))
    rescue ConversionError, JSON::ParserError, Errno::ENOENT
      {}
    end
  end

  def artifact_path(name)
    signature = Digest::SHA256.hexdigest([CACHE_VERSION, @item.source_key, @item.relative_path, @item.file_modified_at.to_f, @item.byte_size].join(":"))
    Rails.root.join("storage", "media_cache", signature.first(2), "#{signature}-#{name}")
  end

  def build(name, wait: true)
    path = artifact_path(name)
    return path if File.file?(path)

    FileUtils.mkdir_p(path.dirname)
    File.open("#{path}.lock", "w") do |lock|
      mode = wait ? File::LOCK_EX : File::LOCK_EX | File::LOCK_NB
      return unless lock.flock(mode)
      return path if File.file?(path)

      extension = path.extname
      temporary_path = "#{path.to_s.delete_suffix(extension)}-#{SecureRandom.hex(5)}#{extension}"
      begin
        yield temporary_path
        raise ConversionError unless File.size?(temporary_path)

        File.rename(temporary_path, path)
      ensure
        FileUtils.rm_f(temporary_path)
      end
    end
    path
  end

  def ffmpeg(*arguments)
    success = system("ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error", "-y",
      "-protocol_whitelist", "file,pipe", "-threads", "2", *arguments, out: File::NULL, err: File::NULL)
    raise ConversionError unless success && File.size?(arguments.last)
  end
end
