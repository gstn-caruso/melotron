require "test_helper"
require "tmpdir"

class MediaArtworkTest < ActiveSupport::TestCase
  class Extraction
    attr_reader :attempts

    def initialize(failures:)
      @failures = failures
      @attempts = []
    end

    def call(target)
      @attempts << target
      File.binwrite(target, "partial")
      raise MediaFiles::ConversionError if @attempts.size <= @failures

      File.binwrite(target, "artwork")
    end
  end

  class Files < MediaFiles
    def initialize(item, source, extraction)
      super(item, source)
      @extraction = extraction
    end

    private

    def ffmpeg(*arguments)
      @extraction.call(arguments.last)
    end
  end

  setup do
    @root = Pathname(Dir.mktmpdir)
    @source = MediaSource.new(location: @root.to_s)
    @original = @root.join("Faro.mp3")
    @original.binwrite("original de prueba")
    LibraryScan.new(@source).call
    @item = MediaItem.in_source(@source).sole
  end

  teardown do
    FileUtils.remove_entry(@root) if @root
  end

  test "a temporary extraction failure is retried for the same revision" do
    save_metadata("streams" => [
      { "codec_type" => "audio" },
      { "codec_type" => "video", "disposition" => { "attached_pic" => 1 } }
    ])
    extraction = Extraction.new(failures: 1)

    assert_nil files(extraction).artwork
    refute File.exist?(extraction.attempts.first)
    artwork = files(extraction).artwork
    assert_equal "artwork", artwork&.binread
    assert_equal artwork, files(extraction).artwork
    assert_equal 2, extraction.attempts.size
    assert extraction.attempts.none? { |path| File.exist?(path) }
    assert_equal "original de prueba", @original.binread
  end

  test "lack of metadata is not taken as a known absence of artwork" do
    save_metadata({})
    extraction = Extraction.new(failures: 1)
    assert_nil files(extraction).artwork
    assert_equal "artwork", files(extraction).artwork&.binread
    assert_equal 2, extraction.attempts.size
  end

  test "known absence of a video stream is cached for the indexed revision" do
    save_metadata("streams" => [{ "codec_type" => "audio" }])
    extraction = Extraction.new(failures: 2)

    assert_nil files(extraction).artwork
    assert_nil files(extraction).artwork
    assert_equal 1, extraction.attempts.size
    refute File.exist?(extraction.attempts.first)
    assert_equal "original de prueba", @original.binread
  end

  private

  def files(extraction)
    Files.new(@item, @source, extraction)
  end

  def save_metadata(data)
    @item.create_file_metadata!(byte_size: @item.byte_size, file_modified_at: @item.file_modified_at, data: data)
  end
end
