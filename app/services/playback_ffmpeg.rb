require "open3"

class PlaybackFfmpeg
  def initialize(capture: Open3, io: IO, process: Process)
    @capture = capture
    @io = io
    @process = process
  end

  def start_position(input, video_index, requested, source_start)
    # Copied video must start on a keyframe. Align the audio and the browser timeline to it.
    output, status = @capture.capture2("ffprobe", "-v", "error", "-protocol_whitelist", "file",
      "-select_streams", video_index.to_s, "-read_intervals", "#{requested + source_start}%+#64",
      "-show_entries", "packet=pts_time,flags", "-of", "csv=p=0", input, err: File::NULL)
    return requested unless status.success?

    keyframes = output.each_line.filter_map do |line|
      time, flags = line.strip.split(",", 3)
      Float(time, exception: false) if flags&.include?("K")
    end
    previous = keyframes.select { |time| time <= requested + source_start }.max
    previous ? [previous - source_start, 0].max : requested
  end

  def stream(input, variant, start)
    arguments = ["ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error", "-threads", "2", "-filter_threads", "2",
      "-protocol_whitelist", "file,pipe", "-ss", start.to_s, "-i", input, *variant.arguments, "pipe:1"]

    Enumerator.new do |body|
      @io.popen(arguments, "rb", err: File::NULL) do |pipe|
        finished = false
        loop { body << pipe.readpartial(64.kilobytes) }
      rescue EOFError
        finished = true
      ensure
        # A seek or a closed tab can drop the response while FFmpeg is still writing.
        terminate(pipe.pid) unless finished
      end
    end
  end

  private

  def terminate(pid)
    @process.kill("TERM", pid)
  rescue Errno::ESRCH
    nil
  end

end
