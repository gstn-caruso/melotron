require "digest"
require "fileutils"
require "securerandom"
require "timeout"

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
  EXTRA_FRAME_CACHE = "extra-first-visible-frame-v2.webp"
  EXTRA_FRAME_SAMPLE = "fps=2"
  EXTRA_FRAME_SAMPLE_LIMIT = 20
  EXTRA_FRAME_PROCESS_TIMEOUT = 20
  EXTRA_FRAME_BYTES = 96 * 54

  def initialize(item, source = MediaSource.new)
    @item = item
    @source = source
  end

  def original
    @original ||= @source.file(@item.relative_path)
  end

  def self.stream_type(extension)
    STREAM_TYPES.fetch(extension) { Rack::Mime.mime_type(extension) }
  end

  def stream_type = self.class.stream_type(@item.extension)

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

  def cached_extra_thumbnail
    path = artifact_path(EXTRA_FRAME_CACHE)
    path if webp?(path)
  rescue SystemCallError
    nil
  end

  def prewarm_extra_thumbnail
    return if @item.audio?
    cached = cached_extra_thumbnail
    return cached if cached

    revision = MediaFileRevision.of(@item)
    return unless current_original?(revision)

    build(EXTRA_FRAME_CACHE, valid: method(:webp?)) do |target|
      index = first_useful_extra_frame(target)
      if index
        filter = "#{EXTRA_FRAME_SAMPLE},select=eq(n\\,#{index}),scale='min(1080,iw)':-2"
        extract_webp("-t", "10", "-i", original, "-map", "0:V:0", "-frames:v", "1",
          "-fps_mode", "vfr", "-an", "-vf", filter, "-c:v", "libwebp", "-quality", "83", target, timeout: EXTRA_FRAME_PROCESS_TIMEOUT)
      else
        extract_webp("-t", "10", "-i", original, "-map", "0:V:0", "-frames:v", "1",
          "-an", "-vf", "scale='min(1080,iw)':-2", "-c:v", "libwebp", "-quality", "83", target, timeout: EXTRA_FRAME_PROCESS_TIMEOUT)
      end
      raise ConversionError unless current_original?(revision)
    end
  rescue MediaSource::Unavailable, SystemCallError, ConversionError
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

  # Sample at most 20 tiny grayscale frames across the first ten seconds.
  # A valid frame has both some brightness and actual tonal variation.
  # Encode the first valid sample from the same deterministic fps projection.
  def first_useful_extra_frame(target)
    sample = "#{target}.raw"
    ffmpeg("-t", "10", "-i", original, "-map", "0:V:0", "-an",
      "-vf", "#{EXTRA_FRAME_SAMPLE},scale=96:54,format=gray", "-frames:v", EXTRA_FRAME_SAMPLE_LIMIT.to_s,
      "-f", "rawvideo", sample, timeout: EXTRA_FRAME_PROCESS_TIMEOUT)
    File.open(sample, "rb") do |io|
      EXTRA_FRAME_SAMPLE_LIMIT.times do |index|
        bytes = io.read(EXTRA_FRAME_BYTES)
        break unless bytes&.bytesize == EXTRA_FRAME_BYTES
        return index if useful_extra_frame?(bytes)
      end
    end
    nil
  rescue ConversionError
    nil
  ensure
    FileUtils.rm_f(sample) if sample
  end

  def useful_extra_frame?(bytes)
    histogram = Array.new(256, 0)
    bytes.each_byte { |value| histogram[value] += 1 }
    return false if histogram.take(24).sum > EXTRA_FRAME_BYTES * 0.95

    low = percentile(histogram, EXTRA_FRAME_BYTES * 0.10)
    high = percentile(histogram, EXTRA_FRAME_BYTES * 0.90)
    high - low >= 16
  end

  def percentile(histogram, target)
    count = 0
    histogram.each_with_index do |frequency, value|
      count += frequency
      return value if count >= target
    end
    255
  end

  def current_original?(revision)
    MediaFileRevision.from_stat(File.stat(original)) == revision
  rescue MediaSource::Unavailable, SystemCallError
    false
  end

  def streams(type)
    Array(metadata["streams"]).select { |stream| stream["codec_type"] == type }
  end

  def extract_webp(*arguments, timeout: nil)
    timeout ? ffmpeg(*arguments, timeout: timeout) : ffmpeg(*arguments)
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

  def ffmpeg(*arguments, timeout: nil)
    command = ["ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error", "-y",
      "-protocol_whitelist", "file,pipe", "-threads", "2", *arguments]
    success = if timeout
      pid = Process.spawn(*command, out: File::NULL, err: File::NULL)
      _, status = Timeout.timeout(timeout) { Process.wait2(pid) }
      status.success?
    else
      system(*command, out: File::NULL, err: File::NULL)
    end
    raise ConversionError unless success && File.size?(arguments.last)
  rescue Timeout::Error
    Process.kill("KILL", pid) rescue nil
    Process.wait(pid) rescue nil
    raise ConversionError
  end
end
