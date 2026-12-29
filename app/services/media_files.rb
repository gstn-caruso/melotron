require "digest"
require "fileutils"
require "securerandom"

class MediaFiles
  class ConversionError < StandardError; end

  STREAM_TYPES = {
    ".aac" => "audio/aac",
    ".flac" => "audio/flac",
    ".m4a" => "audio/mp4",
    ".mka" => "audio/matroska",
    ".mkv" => "video/matroska",
    ".m2ts" => "video/mp2t",
    ".m4v" => "video/mp4",
    ".ogg" => "audio/ogg",
    ".opus" => "audio/ogg",
    ".wav" => "audio/wav"
  }.freeze
  TEXT_SUBTITLES = %w[subrip ass ssa webvtt mov_text text].freeze
  CACHE_VERSION = 1

  def initialize(item, source = MediaSource.new)
    @item = item
    @source = source
  end

  def original
    @original ||= @source.file(@item.relative_path)
  end

  def stream_type
    STREAM_TYPES.fetch(@item.extension) { Rack::Mime.mime_type(@item.extension) }
  end

  def metadata
    @metadata ||= MediaProbe.new(@source).read(@item) || {}
  end

  def cached_backdrop
    path = artifact_path("backdrop.webp")
    path if webp?(path)
  end

  def cached_artwork
    path = artifact_path("art.webp")
    path if webp?(path)
  rescue SystemCallError
    nil
  end

  def cached_thumbnail
    cached_backdrop || cached_artwork
  rescue SystemCallError
    nil
  end

  def prewarm_thumbnail
    cached = cached_thumbnail
    return cached if cached

    revision = MediaFileRevision.of(@item)
    return unless current_original?(revision)

    artwork(backdrop: true, expected_revision: revision)
  rescue MediaSource::Unavailable, SystemCallError
    nil
  end

  def artwork(backdrop: false, expected_revision: nil)
    if !backdrop && @item.artwork_path.present?
      begin
        return @source.file(@item.artwork_path)
      rescue MediaSource::Unavailable
        # The sidecar may have disappeared since the last scan.
      end
    end
    name = backdrop && !@item.audio? ? "backdrop" : "art"
    return if File.exist?(artifact_path("absent-#{name}"))

    build("#{name}.webp", valid: method(:webp?)) do |target|
      filters = ["-frames:v", "1", "-vf", "scale='min(1080,iw)':-2", "-c:v", "libwebp", "-quality", "83"]
      if @item.audio?
        extract_webp("-i", original, "-map", "0:v:0", *filters, target)
      else
        begin
          extract_webp("-ss", backdrop ? "120" : "30", "-i", original, "-map", "0:V:0", *filters, target)
        rescue ConversionError
          extract_webp("-i", original, "-map", "0:V:0", *filters, target)
        end
      end
      raise ConversionError if expected_revision && !current_original?(expected_revision)
    end
  rescue ConversionError
    FileUtils.touch(artifact_path("absent-#{name}")) if (!expected_revision || current_original?(expected_revision)) && artwork_absent?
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

  def subtitle_preference_key(track)
    return track unless track.start_with?("file-")

    path = @item.subtitles.fetch(track.delete_prefix("file-").to_i)
    "file-#{Digest::SHA256.hexdigest(path)}"
  end

  def subtitle(key)
    return unless subtitle_tracks.any? { |id, _| id == key }

    type, index = key.split("-")
    if type == "file"
      input = @source.file(@item.subtitles.fetch(index.to_i))
      return input if File.extname(input).downcase == ".vtt"
    end

    name = input ? external_subtitle_artifact_name(key, input) : "#{key}.vtt"
    build(name) do |target|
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

  def current_original?(revision)
    MediaFileRevision.from_stat(File.stat(original)) == revision
  rescue MediaSource::Unavailable, SystemCallError
    false
  end

  def streams(type)
    Array(metadata["streams"]).select { |stream| stream["codec_type"] == type }
  end

  def extract_webp(*arguments)
    ffmpeg(*arguments)
    raise ConversionError unless webp?(arguments.last)
  end

  def webp?(path)
    header = File.binread(path, 12)
    header&.start_with?("RIFF") && header.byteslice(8, 4) == "WEBP"
  rescue Errno::ENOENT
    false
  end

  def artwork_absent?
    inspected = metadata["streams"]
    return false unless inspected.is_a?(Array)

    inspected.none? do |stream|
      stream["codec_type"] == "video" && (@item.audio? ||
        (stream.dig("disposition", "attached_pic") != 1 && stream.dig("disposition", "timed_thumbnails") != 1))
    end
  end

  def external_subtitle_artifact_name(track, input)
    file = File.stat(input)
    signature = Digest::SHA256.hexdigest([subtitle_preference_key(track), file.dev, file.ino,
      file.size, file.mtime.to_r, file.ctime.to_r].join(":"))
    "file-#{signature}.vtt"
  rescue SystemCallError
    raise MediaSource::Unavailable, I18n.t("messages.source_missing")
  end

  def artifact_path(name)
    revision = MediaFileRevision.of(@item)
    signature = Digest::SHA256.hexdigest([CACHE_VERSION, @item.source_key, @item.relative_path, *revision.artifact_key].join(":"))
    Rails.root.join("storage", "media_cache", signature.first(2), "#{signature}-#{name}")
  end

  def build(name, valid: File.method(:file?))
    path = artifact_path(name)
    return path if valid.call(path)

    FileUtils.mkdir_p(path.dirname)
    File.open("#{path}.lock", "w") do |lock|
      return unless lock.flock(File::LOCK_EX)
      return path if valid.call(path)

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
