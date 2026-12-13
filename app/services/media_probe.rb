require "json"
require "open3"

class MediaProbe
  def initialize(source = MediaSource.new)
    @source = source
  end

  def refresh
    @source.root
    pending = MediaItem.in_source(@source).left_joins(:file_metadata).where(<<~SQL)
      media_file_metadata.id IS NULL
      OR media_file_metadata.byte_size != media_items.byte_size
      OR media_file_metadata.file_modified_at != media_items.file_modified_at
    SQL
    pending.find_each.count { |item| read(item) }
  rescue MediaSource::Unavailable
    0
  end

  def audio_durations(tracks, cached_only: false)
    tracks.to_h do |track|
      data = cached_only ? cached_metadata(track) : read(track)
      [track.id, audio_duration(data)]
    end
  end

  def read(item)
    return unless item.source_key == @source.key

    saved = cached_metadata(item)
    return saved if saved

    path = @source.file(item.relative_path)
    stat = File.stat(path)
    return unless matches_file?(item, stat)

    data = probe(path)
    return unless data && matches_file?(item, File.stat(path))

    item.with_lock do
      # The catalog may have changed while ffprobe was reading the file.
      if item.available? && matches_file?(item, stat)
        MediaFileMetadata.upsert({ media_item_id: item.id, byte_size: item.byte_size,
          file_modified_at: item.file_modified_at, data: data }, unique_by: :media_item_id)
        data
      end
    end
  rescue MediaSource::Unavailable, SystemCallError, JSON::ParserError
    nil
  end

  private

  def cached_metadata(item)
    saved = item.file_metadata
    saved.data if saved && saved.byte_size == item.byte_size && saved.file_modified_at == item.file_modified_at
  end

  def audio_duration(data)
    return unless data

    duration = positive_duration(data.dig("format", "duration"))
    return duration if duration

    Array(data["streams"]).filter_map do |stream|
      positive_duration(stream["duration"]) if stream["codec_type"] == "audio"
    end.max
  end

  def positive_duration(value)
    duration = Float(value, exception: false)
    duration if duration&.finite? && duration.positive?
  end

  def matches_file?(item, stat)
    stat.size == item.byte_size && stat.mtime.floor(6) == item.file_modified_at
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
