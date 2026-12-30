require "json"
require "tempfile"
require "timeout"

class MediaProbe
  MAX_OUTPUT = 1.megabyte
  PROBE_TIMEOUT = 10

  def initialize(source = MediaSource.new, command: ["ffprobe"], timeout: PROBE_TIMEOUT)
    @source, @command, @timeout = source, command, timeout
  end

  def refresh
    @source.root
    pending_items.find_each.count { |item| read(item) }
  rescue MediaSource::Unavailable
    0
  end

  def pending_items
    items = MediaItem.in_source(@source)
    current = MediaFileMetadata.current_revision.merge(items).select(:media_item_id)
    items.where.not(id: current)
  end

  def audio_durations(tracks, cached_only: false)
    tracks.to_h do |track|
      data = cached_only ? cached_metadata(track) : read(track)
      [track.id, self.class.audio_duration(data)]
    end
  end

  def read(item)
    return unless item.source_key == @source.key

    saved = cached_metadata(item)
    return saved if saved

    path = @source.file(item.relative_path)
    revision = MediaFileRevision.of(item)
    return unless MediaFileRevision.from_stat(File.stat(path)) == revision

    data = probe(path)
    return unless data && MediaFileRevision.from_stat(File.stat(path)) == revision

    item.with_lock do
      # The catalog may have changed while ffprobe was reading the file.
      if item.available? && MediaFileRevision.of(item) == revision
        MediaFileMetadata.upsert({ media_item_id: item.id, **revision.to_h, data: data }, unique_by: :media_item_id)
        data
      end
    end
  rescue MediaSource::Unavailable, SystemCallError, JSON::ParserError
    nil
  end

  def self.audio_duration(data)
    return unless data

    duration = positive_duration(data.dig("format", "duration"))
    return duration if duration

    Array(data["streams"]).filter_map do |stream|
      positive_duration(stream["duration"]) if stream["codec_type"] == "audio"
    end.max
  end

  def self.positive_duration(value)
    duration = Float(value, exception: false)
    duration if duration&.finite? && duration.positive?
  end
  private_class_method :positive_duration

  private

  def cached_metadata(item)
    saved = item.file_metadata
    saved.data if saved&.current_for?(item)
  end

  def probe(path)
    Tempfile.create("media-probe") do |output|
      pid = Process.spawn(*@command, "-v", "error", "-protocol_whitelist", "file",
        "-probesize", "5000000", "-analyzeduration", "5000000", "-show_format", "-show_streams",
        "-of", "json", path, out: output, err: File::NULL, rlimit_fsize: MAX_OUTPUT)
      begin
        _, status = Timeout.timeout(@timeout) { Process.wait2(pid) }
      rescue Timeout::Error
        terminate_probe(pid)
        return
      end
      return unless status.success? && output.size <= MAX_OUTPUT

      output.rewind
      data = JSON.parse(output.read(MAX_OUTPUT + 1))
      return unless data.is_a?(Hash)

      data["format"]&.delete("filename")
      data
    end
  end

  def terminate_probe(pid)
    Process.kill("KILL", pid)
    Timeout.timeout(1) { Process.waitpid(pid) }
  rescue Errno::ECHILD
    nil
  rescue SystemCallError, Timeout::Error
    # An uninterruptible NAS read may delay exit despite SIGKILL. Reap it
    # asynchronously instead of retaining the periodic worker indefinitely.
    Process.detach(pid) rescue nil
  end
end
