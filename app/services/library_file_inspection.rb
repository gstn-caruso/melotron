require "digest"
require "timeout"

class LibraryFileInspection
  MAX_HASH_BYTES = 128.megabytes
  Result = Data.define(:status, :checksum)

  def initialize(source, probe: method(:probe_file))
    @source = source
    @probe = probe
  end

  def call(item, revision:, verify_checksum: false)
    path = @source.file(item.relative_path)
    return Result.new("changed", nil) unless same_revision?(path, revision)

    # Do not update the catalogue's metadata cache from a diagnostic check.
    status = @probe.call(path) ? "ok" : "inspection_failed"
    digest = checksum(path, revision.byte_size) if verify_checksum
    return Result.new("changed", nil) unless same_revision?(path, revision)

    Result.new(status, digest)
  rescue MediaSource::Unavailable, SystemCallError, IOError
    Result.new("inaccessible", nil)
  rescue Timeout::Error
    Result.new("inspection_failed", nil)
  end

  private

  def same_revision?(path, revision)
    MediaFileRevision.from_stat(File.stat(path)) == revision
  end

  def checksum(path, byte_size)
    return unless byte_size.between?(1, MAX_HASH_BYTES)

    hash = Digest::SHA256.new
    remaining = byte_size
    File.open(path, "rb") do |file|
      while remaining.positive?
        bytes = file.read([remaining, 1.megabyte].min)
        return unless bytes.present?

        remaining -= bytes.bytesize
        hash.update(bytes)
      end
      return unless file.read(1).nil?
    end
    hash.hexdigest
  end

  def probe_file(path)
    pid = Process.spawn("ffprobe", "-v", "error", "-protocol_whitelist", "file", "-probesize", "5000000",
      "-analyzeduration", "5000000", "-show_entries", "format=format_name", path,
      out: File::NULL, err: File::NULL)
    _, status = Timeout.timeout(10) { Process.wait2(pid) }
    status.success?
  rescue Timeout::Error
    Process.kill("KILL", pid) rescue nil
    Process.wait(pid) rescue nil
    false
  rescue Errno::ENOENT
    false
  end
end
