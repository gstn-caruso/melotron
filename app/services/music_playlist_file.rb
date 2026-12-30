# M3U8 refers only to cataloged tracks, relative to the library root. No file
# reads from the NAS, network access or resolution of external URLs.
class MusicPlaylistFile
  class Invalid < StandardError; end

  MAX_BYTES = 1.megabyte
  MAX_LINE = 4096
  Import = Data.define(:tracks, :skipped_lines)

  def initialize(tracks:)
    @tracks = tracks
  end

  def read(upload)
    raise Invalid unless upload.respond_to?(:original_filename)

    text = upload.read(MAX_BYTES + 1).to_s.dup.force_encoding(Encoding::UTF_8)
    raise Invalid if text.bytesize > MAX_BYTES || !text.valid_encoding?

    lines = text.delete_prefix("\uFEFF").each_line.with_index(1).filter_map do |line, number|
      content = line.delete_suffix("\n").delete_suffix("\r")
      raise Invalid if content.bytesize > MAX_LINE
      next if content.blank? || content.start_with?("#")

      [number, relative_path(content)]
    end
    raise Invalid if lines.size > Playlist::MAX_ITEMS

    paths = lines.filter_map(&:last).uniq
    by_path = @tracks.where(relative_path: paths).index_by(&:relative_path)
    resolved, skipped = [], []
    lines.each do |number, path|
      if path && (track = by_path[path])
        resolved << track
      else
        skipped << number
      end
    end
    Import.new(resolved, skipped)
  end

  def self.write(entries, source:)
    paths = entries.map do |entry|
      raise Invalid unless entry.media_item.audio? && entry.media_item.source_key == source.key

      path = entry.media_item.relative_path
      raise Invalid unless safe_path(path) == path && path.bytesize <= MAX_LINE - 2

      "./#{path}"
    end
    text = (["#EXTM3U"] + paths).join("\n") + "\n"
    raise Invalid if text.bytesize > MAX_BYTES

    text
  end

  def self.safe_path(value)
    path = value.to_s.tr("\\", "/").delete_prefix("./")
    return if path.blank? || path.start_with?("/") || path.match?(/\A[a-z][a-z0-9+.-]*:/i) || path.match?(/[[:cntrl:]]/)
    return if path.split("/", -1).any? { |part| part.empty? || part == "." || part == ".." }

    path
  end

  private

  def relative_path(value)
    self.class.safe_path(value)
  end
end
