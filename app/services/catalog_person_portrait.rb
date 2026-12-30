require "tempfile"
require "timeout"

# Only raster thumbnails from Commons are admitted; re-encode a single
# bounded frame with no metadata or external decoder protocols.
class CatalogPersonPortrait
  def render(bytes)
    return unless bytes.is_a?(String) && bytes.bytesize.between?(12, CatalogPersonProfile::MAX_BYTES)
    format = if bytes.start_with?("\xFF\xD8\xFF".b)
      "jpeg_pipe"
    elsif bytes.start_with?("\x89PNG\r\n\x1A\n".b)
      "png_pipe"
    end
    return unless format
    Tempfile.create("person-input") do |input|
      input.binmode
      input.write(bytes)
      input.flush
      Tempfile.create(["person-output", ".webp"]) do |output|
        pid = Process.spawn("ffmpeg", "-nostdin", "-v", "error", "-y", "-protocol_whitelist", "file",
          "-max_alloc", "33554432", "-threads", "1", "-f", format, "-i", input.path,
          "-map_metadata", "-1", "-frames:v", "1", "-vf", "scale=480:480:force_original_aspect_ratio=decrease",
          "-c:v", "libwebp", "-quality", "80", "-f", "webp", output.path, out: File::NULL, err: File::NULL)
        _, status = Timeout.timeout(10) { Process.wait2(pid) }
        pid = nil
        return File.binread(output.path) if status.success? && output.size.between?(12, CatalogPersonProfile::MAX_BYTES)
      ensure
        if pid
          Process.kill("KILL", pid) rescue nil
          Process.wait(pid) rescue nil
        end
      end
    end
  rescue Timeout::Error, SystemCallError, IOError
    nil
  end
end
