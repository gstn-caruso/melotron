require "tempfile"
require "timeout"

# Only raster thumbnails from Commons are admitted; re-encode a single
# bounded frame with no metadata or external decoder protocols.
class CatalogPersonPortrait
  MAX_PIXELS = 4_000_000
  MAX_DIMENSION = 480
  MAX_INPUT_DIMENSION = 4096

  # The renderer writes one lossy VP8 frame without alpha or metadata.
  # Check the RIFF envelope, exact chunk size, key-frame marker and geometry.
  def self.valid_webp?(bytes)
    return false unless bytes.is_a?(String) && bytes.bytesize.between?(30, CatalogPersonProfile::MAX_BYTES) &&
      bytes.start_with?("RIFF") && bytes.byteslice(8, 8) == "WEBPVP8 " && bytes.byteslice(4, 4).unpack1("V") == bytes.bytesize - 8
    size = bytes.byteslice(16, 4).unpack1("V")
    return false unless size >= 10 && 20 + size + size % 2 == bytes.bytesize && bytes.getbyte(20).even? && bytes.byteslice(23, 3) == "\x9d\x01\x2a".b
    width, height = bytes.byteslice(26, 4).unpack("vv").map { |value| value & 0x3fff }
    width.between?(1, MAX_DIMENSION) && height.between?(1, MAX_DIMENSION)
  end

  def render(bytes, expected: nil)
    if expected
      return unless expected.is_a?(CommonsUnscaledImage) && expected.valid? && bytes.is_a?(String) && bytes.bytesize == expected.size
    end
    return unless bytes.is_a?(String) && bytes.bytesize.between?(12, CatalogPersonProfile::MAX_BYTES)
    format = if bytes.start_with?("\xFF\xD8\xFF".b)
      "jpeg_pipe"
    elsif bytes.start_with?("\x89PNG\r\n\x1A\n".b)
      "png_pipe"
    end
    return unless format
    return if expected && expected.mime != (format == "jpeg_pipe" ? "image/jpeg" : "image/png")
    Tempfile.create("person-input") do |input|
      input.binmode
      input.write(bytes)
      input.flush
      return unless bounded_dimensions?(input.path, format, expected: expected)
      Tempfile.create(["person-output", ".webp"]) do |output|
        success = run("ffmpeg", "-nostdin", "-v", "error", "-y", "-protocol_whitelist", "file",
          "-max_alloc", "33554432", "-threads", "1", "-max_pixels", MAX_PIXELS.to_s, "-f", format, "-i", input.path,
          "-map_metadata", "-1", "-frames:v", "1", "-vf", "scale=480:480:force_original_aspect_ratio=decrease",
          "-pix_fmt", "yuv420p", "-c:v", "libwebp", "-quality", "80", "-f", "webp", output.path, limit: CatalogPersonProfile::MAX_BYTES)
        data = File.binread(output.path, CatalogPersonProfile::MAX_BYTES + 1) if success
        data if self.class.valid_webp?(data)
      end
    end
  rescue SystemCallError, IOError
    nil
  end

  private

  def bounded_dimensions?(path, format, expected: nil)
    Tempfile.create("person-probe") do |output|
      success = run("ffprobe", "-v", "error", "-protocol_whitelist", "file", "-max_alloc", "33554432",
        "-max_pixels", MAX_PIXELS.to_s, "-f", format, "-select_streams", "v:0", "-show_entries", "stream=width,height",
        "-of", "csv=p=0", path, out: output, limit: 4096)
      next false unless success
      width, height = File.binread(output.path, 4096).strip.split(",").map { |value| Integer(value, exception: false) }
      width && height && width.between?(1, MAX_INPUT_DIMENSION) && height.between?(1, MAX_INPUT_DIMENSION) &&
        width * height <= MAX_PIXELS && (!expected || [width, height] == [expected.width, expected.height])
    end
  end

  def run(*args, out: File::NULL, limit:)
    pid = Process.spawn(*args, out: out, err: File::NULL, pgroup: true, rlimit_fsize: limit)
    _, status = Timeout.timeout(10) { Process.wait2(pid) }
    pid = nil
    status.success?
  rescue Timeout::Error
    false
  ensure
    if pid
      Process.kill("KILL", -pid) rescue nil
      begin
        Timeout.timeout(1) { Process.waitpid(pid) }
      rescue Timeout::Error
        Process.detach(pid) rescue nil
      rescue Errno::ECHILD
        nil
      end
    end
  end
end
