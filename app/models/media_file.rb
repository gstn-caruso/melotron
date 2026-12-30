# Physical indexed support for a playable work. It is a value object: the
# catalogue item retains identity and user history when its revision changes.
class MediaFile < Data.define(:source_key, :relative_path, :revision)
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

  def self.of(item)
    new(item.source_key, item.relative_path, MediaFileRevision.of(item))
  end

  def self.extension_for(path)
    File.extname(path).downcase
  end

  def extension = self.class.extension_for(relative_path)

  def self.stream_type(extension)
    STREAM_TYPES.fetch(extension) { Rack::Mime.mime_type(extension) }
  end

  def stream_type = self.class.stream_type(extension)

  def path_in(source)
    raise MediaSource::Unavailable, I18n.t("messages.source_outside") unless source.key == source_key

    source.file(relative_path)
  end

  def current_at?(path, expected_revision: revision)
    MediaFileRevision.from_stat(File.stat(path)) == expected_revision
  rescue SystemCallError
    false
  end
end
