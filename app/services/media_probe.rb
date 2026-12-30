require "json"
require "open3"

class MediaProbe
  def initialize(source = MediaSource.new)
    @source = source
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
    output, status = Open3.capture2("ffprobe", "-v", "error", "-protocol_whitelist", "file",
      "-probesize", "5000000", "-analyzeduration", "5000000", "-show_format", "-show_streams",
      "-of", "json", path, err: File::NULL)
    return unless status.success?

    data = JSON.parse(output)
    data["format"]&.delete("filename")
    data
  end
end
