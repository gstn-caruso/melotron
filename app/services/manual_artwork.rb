require "digest"
require "fileutils"
require "tempfile"
require "timeout"

class ManualArtwork
  class Invalid < StandardError; end
  MAX_BYTES = 8.megabytes
  MAX_DIMENSION = 4096
  MAX_PIXELS = 16_000_000
  FORMATS = { "jpeg_pipe" => "mjpeg", "png_pipe" => "png", "webp_pipe" => "webp" }.freeze

  def self.path(entry)
    digest = entry.manual_metadata["artwork"]
    return unless digest.to_s.match?(/\A[0-9a-f]{64}\z/)

    file = directory(entry).join("#{digest}.webp")
    file if File.file?(file)
  end

  def self.directory(entry)
    Rails.root.join("storage", "manual-artwork", entry.source_key)
  end

  def initialize(entry)
    @entry = entry
  end

  def store(upload)
    raise Invalid unless upload.respond_to?(:tempfile) && upload.size.between?(1, MAX_BYTES)

    input = upload.tempfile.path
    format = input_format(input)
    raise Invalid unless format

    width, height = dimensions(input, format)
    raise Invalid unless width.between?(1, MAX_DIMENSION) && height.between?(1, MAX_DIMENSION) && width * height <= MAX_PIXELS

    ratio = [1.0, 1600.0 / width, 1600.0 / height].min
    scale = "scale=#{(width * ratio).floor}:#{(height * ratio).floor}"
    directory = self.class.directory(@entry)
    FileUtils.mkdir_p(directory)
    Tempfile.create(["manual-", ".webp"], directory) do |output|
      success = run("ffmpeg", "-nostdin", "-v", "error", "-y", "-protocol_whitelist", "file",
        "-max_alloc", "67108864", "-f", format, "-i", input, "-map_metadata", "-1", "-frames:v", "1",
        "-vf", scale, "-c:v", "libwebp", "-quality", "85",
        "-f", "webp", output.path)
      raise Invalid unless success && File.size(output.path).between?(12, MAX_BYTES) && input_format(output.path) == "webp_pipe"

      digest = Digest::SHA256.file(output.path).hexdigest
      File.rename(output.path, directory.join("#{digest}.webp"))
      digest
    end
  rescue SystemCallError, IOError, JSON::ParserError, Timeout::Error
    raise Invalid
  end

  private

  def input_format(path)
    bytes = File.binread(path, 12)
    return "jpeg_pipe" if bytes.start_with?("\xFF\xD8\xFF".b)
    return "png_pipe" if bytes.start_with?("\x89PNG\r\n\x1A\n".b)
    "webp_pipe" if bytes.start_with?("RIFF") && bytes.byteslice(8, 4) == "WEBP"
  end

  def dimensions(path, format)
    Tempfile.create("manual-probe") do |output|
      success = run("ffprobe", "-v", "error", "-protocol_whitelist", "file", "-max_alloc", "67108864",
        "-f", format, "-select_streams", "v:0", "-show_entries", "stream=codec_name,width,height",
        "-of", "json", path, out: output)
      raise Invalid unless success && output.size <= 4096

      output.rewind
      stream = JSON.parse(output.read).fetch("streams", []).first || {}
      raise Invalid unless stream["codec_name"] == FORMATS.fetch(format)

      [stream["width"].to_i, stream["height"].to_i]
    end
  end

  def run(*args, out: File::NULL)
    pid = Process.spawn(*args, out: out, err: File::NULL)
    _, status = Timeout.timeout(12) { Process.wait2(pid) }
    status.success?
  rescue Timeout::Error
    Process.kill("KILL", pid) rescue nil
    Process.wait(pid) rescue nil
    false
  end
end
