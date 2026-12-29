require "tempfile"
require "timeout"
require "stringio"
require "marcel"

# Only accept raster image uploads. Probe dimensions before re-encoding a single
# frame with the existing FFmpeg tools; never interpret a submitted URI or shell.
class MusicPlaylistCover
  class Invalid < StandardError; end

  MAX_INPUT = 5.megabytes
  MAX_OUTPUT = 512.kilobytes
  MAX_PIXELS = 16_000_000
  MAX_SIDE = 6000
  FORMATS = { "image/png" => ".png", "image/jpeg" => ".jpg", "image/webp" => ".webp" }.freeze

  def self.read(upload)
    raise Invalid unless upload.respond_to?(:original_filename)

    bytes = upload.read(MAX_INPUT + 1).to_s
    raise Invalid if bytes.empty? || bytes.bytesize > MAX_INPUT

    mime = Marcel::MimeType.for(StringIO.new(bytes))
    extension = FORMATS[mime]
    raise Invalid unless extension

    Tempfile.create(["melotron-playlist-cover", extension], binmode: true) do |input|
      input.write(bytes)
      input.flush
      Tempfile.create(["melotron-playlist-cover", ".info"], binmode: true) do |info|
        run!("ffprobe", "-v", "error", "-protocol_whitelist", "file", "-max_alloc", "67108864", "-f", "image2", "-pattern_type", "none",
          "-select_streams", "v:0", "-show_entries", "stream=width,height", "-of", "csv=p=0", input.path, output: info)
        info.rewind
        width, height = info.read(128).strip.split(",").map { |value| Integer(value, exception: false) }
        raise Invalid unless [width, height].all? { |value| value && value.between?(1, MAX_SIDE) } && width * height <= MAX_PIXELS
      end

      Tempfile.create(["melotron-playlist-cover", ".webp"], binmode: true) do |output|
        run!("ffmpeg", "-hide_banner", "-nostdin", "-v", "error", "-y", "-protocol_whitelist", "file",
          "-max_alloc", "67108864", "-threads", "1", "-filter_threads", "1", "-f", "image2", "-pattern_type", "none",
          "-i", input.path, "-map", "0:v:0", "-frames:v", "1", "-vf", "scale=600:600:force_original_aspect_ratio=decrease",
          "-map_metadata", "-1", "-c:v", "libwebp", "-quality", "85", "-fs", MAX_OUTPUT.to_s, output.path)
        image = File.binread(output.path, MAX_OUTPUT + 1)
        raise Invalid unless image.bytesize.between?(12, MAX_OUTPUT) && image.start_with?("RIFF") && image[8, 4] == "WEBP"

        image
      end
    end
  rescue SystemCallError, Timeout::Error
    raise Invalid
  end

  def self.run!(*arguments, output: File::NULL)
    pid = Process.spawn(*arguments, out: output, err: File::NULL)
    _, status = Timeout.timeout(10) { Process.wait2(pid) }
    raise Invalid unless status.success?
  rescue Timeout::Error
    Process.kill("KILL", pid) rescue Errno::ESRCH
    Process.waitpid(pid) rescue Errno::ECHILD
    raise Invalid
  end

  private_class_method :run!
end
