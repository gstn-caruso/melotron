class MediaReadCache
  MAX_FILE_BYTES = 1.megabyte
  TTL = 5.minutes

  def initialize(entry, cache: Rails.cache)
    @entry = entry
    @cache = cache
  end

  def fetch(*parts, &block)
    # The scan token also invalidates entries in processes other than the scanner.
    key = ["media", @entry.source_key, @entry.scan_token, @entry.class.table_name, @entry.id, *parts]
    @cache.fetch(key, expires_in: TTL, skip_nil: true, &block)
  end

  def file_body(path, body, length:, range:)
    return body unless length.between?(1, MAX_FILE_BYTES)

    cached_body(path, body, length: length, range: range)
  end

  private

  def cached_body(path, body, length:, range:)
    file = File.stat(path)
    content = nil
    cached = fetch("file", path.to_s, file.dev, file.ino, file.size, file.mtime.to_r, file.ctime.to_r, range) do
      content = +"".b
      body.each { |chunk| content << chunk }
      content if content.bytesize == length
    end
    [cached || content]
  ensure
    body.close if body.respond_to?(:close)
  end
end
