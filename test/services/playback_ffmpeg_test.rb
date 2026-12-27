require "test_helper"

class PlaybackFfmpegTest < ActiveSupport::TestCase
  Status = Data.define(:success?)
  Capture = Data.define(:output, :success) do
    def capture2(*arguments, **options)
      [output, Status.new(success)]
    end
  end

  class Pipe
    attr_reader :pid

    def initialize(chunks)
      @chunks = chunks.dup
      @pid = 123
    end

    def readpartial(_size)
      raise EOFError if @chunks.empty?

      @chunks.shift
    end
  end

  class PipeOpener
    attr_reader :arguments

    def initialize(chunks)
      @chunks = chunks
    end

    def popen(arguments, _mode, **_options)
      @arguments = arguments
      yield Pipe.new(@chunks)
    end
  end

  class ProcessControl
    attr_reader :terminated

    def initialize
      @terminated = []
    end

    def kill(signal, pid)
      @terminated << [signal, pid]
    end
  end

  test "aligns a copied video to the preceding keyframe accounting for media offset" do
    capture = Capture.new("0,K_\n1,K_\n1.5,__\n2,K_\n4,K_\n", true)
    ffmpeg = PlaybackFfmpeg.new(capture: capture)
    assert_equal 1.5, ffmpeg.start_position("test.mkv", 0, 1.8, 0.5)
  end

  test "keeps the requested seek when no preceding keyframe is detected or probe fails" do
    assert_equal 1.0, PlaybackFfmpeg.new(capture: Capture.new("2,K_\n", true))
      .start_position("test.mkv", 0, 1.0, 0)
    assert_equal 1.0, PlaybackFfmpeg.new(capture: Capture.new("", false))
      .start_position("test.mkv", 0, 1.0, 0)
  end

  test "streams an explicitly selected HEVC copy with lossless audio without terminating a finished process" do
    opener = PipeOpener.new(["first", "second"])
    process = ProcessControl.new
    ffmpeg = PlaybackFfmpeg.new(io: opener, process: process)

    assert_equal ["first", "second"], ffmpeg.stream("test.mkv", variant, 0).to_a
    assert_empty process.terminated
    assert_includes opener.arguments.each_cons(2).to_a, ["-map", "0:0"]
    assert_includes opener.arguments.each_cons(2).to_a, ["-map", "0:2"]
    assert_includes opener.arguments.each_cons(2).to_a, ["-c:v", "copy"]
    assert_includes opener.arguments.each_cons(2).to_a, ["-tag:v", "hvc1"]
    assert_includes opener.arguments.each_cons(2).to_a, ["-c:a", "flac"]
  end

  test "terminates FFmpeg when the response consumer closes before finishing" do
    opener = PipeOpener.new(["first", "second"])
    process = ProcessControl.new
    ffmpeg = PlaybackFfmpeg.new(io: opener, process: process)
    ffmpeg.stream("test.mkv", variant, 0).each { break }

    assert_equal [["TERM", 123]], process.terminated
  end

  private

  def variant
    video = { "index" => 0, "codec_type" => "video", "codec_name" => "hevc",
      "profile" => "Main 10", "level" => 153 }
    audio = { "index" => 2, "codec_type" => "audio", "codec_name" => "ac3", "channels" => 6 }
    PlaybackFormats.new(audio_only: false, video: video, stream_type: "video/matroska")
      .variants(audio, include_original: true).find { |candidate| candidate.name == "mp4-lossless" }
  end
end
