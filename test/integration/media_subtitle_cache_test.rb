require "test_helper"
require "tmpdir"

class MediaSubtitleCacheTest < ActionDispatch::IntegrationTest
  setup do
    @original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    @root = Pathname(Dir.mktmpdir)
    ENV["MELOTRON_MEDIA_SOURCE"] = @root.to_s
    @source = MediaSource.new
    @root.join("Faro.mp4").binwrite("video de prueba")
    @spanish = @root.join("Faro.es.srt")
    @english = @root.join("Faro.en.srt")
    write_subtitle(@spanish, "Hola")
    write_subtitle(@english, "Hello")
    LibraryScan.new(@source).call
    @item = MediaItem.in_source(@source).sole
    @item.create_file_metadata!(byte_size: @item.byte_size, file_modified_at: @item.file_modified_at,
      data: { "format" => { "duration" => "1" } })
    post sign_in_path, params: { profile_id: Profile.create!(name: "Julia").id }
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @original_source
    Rails.cache = @original_cache
    FileUtils.remove_entry(@root) if @root
  end

  test "serves an edited sidecar without reindexing the media or invalidating other tracks" do
    spanish_path = files.subtitle(track_for(@spanish))
    english_path = files.subtitle(track_for(@english))
    get media_subtitle_path(@item, track_for(@spanish))
    assert_response :success
    assert_includes response.body, "Hola"

    write_subtitle(@spanish, "Adios")
    get media_subtitle_path(@item, track_for(@spanish))
    assert_response :success
    assert_includes response.body, "Adios"
    assert_not_equal spanish_path, files.subtitle(track_for(@spanish))
    assert_equal english_path, files.subtitle(track_for(@english))
  end

  test "reordering external subtitle indices keeps each conversion with its track" do
    spanish_path = files.subtitle(track_for(@spanish))
    english_path = files.subtitle(track_for(@english))
    @item.update!(subtitles: @item.subtitles.reverse)

    assert_equal spanish_path, files.subtitle(track_for(@spanish))
    assert_equal english_path, files.subtitle(track_for(@english))
    get media_subtitle_path(@item, track_for(@english))
    assert_response :success
    assert_includes response.body, "Hello"
  end

  test "serves VTT sidecars and converts embedded subtitle streams" do
    vtt = @root.join("Faro.fr.vtt")
    vtt.write("WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nBonjour\n")
    @item.update!(subtitles: [*@item.subtitles, vtt.basename.to_s])
    assert_equal vtt.to_s, files.subtitle(track_for(vtt))

    video = @root.join("Isla.mkv")
    assert system("ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "color=s=32x32:d=1",
      "-i", @spanish.to_s, "-c:v", "libvpx", "-threads", "1", "-c:s", "srt", video.to_s)
    LibraryScan.new(@source).call
    embedded = MediaItem.in_source(@source).find_by!(relative_path: video.basename.to_s)
    media = MediaFiles.new(embedded, @source)
    track, = media.subtitle_tracks.sole
    assert_match(/\Astream-/, track)
    path = media.subtitle(track)
    assert_includes path.read, "Hola"
    assert_equal path, MediaFiles.new(embedded, @source).subtitle(track)
  end

  test "concurrent conversion publishes one complete artifact and a failed conversion leaves no temporary VTT" do
    media = Array.new(2) { files.tap(&:metadata) }
    ready = Queue.new
    start = Queue.new
    track = track_for(@spanish)
    before = converted_subtitles
    requests = media.map do |request|
      Thread.new do
        ready << true
        start.pop
        request.subtitle(track)
      end
    end
    media.size.times { ready.pop }
    media.size.times { start << true }
    paths = requests.map(&:value)
    assert_equal paths.first, paths.last
    assert_includes paths.first.read, "Hola"
    assert_equal [paths.first.to_s], converted_subtitles - before

    @english.write("not a subtitle")
    before = converted_subtitles
    assert_raises(MediaFiles::ConversionError) { files.subtitle(track_for(@english)) }
    assert_equal before, converted_subtitles
  end

  private

  def converted_subtitles
    Dir.glob(Rails.root.join("storage", "media_cache", "**", "*.vtt")).sort
  end

  def files
    MediaFiles.new(@item, @source)
  end

  def track_for(path)
    "file-#{@item.subtitles.index(path.basename.to_s)}"
  end

  def write_subtitle(path, text)
    path.write("1\n00:00:00,000 --> 00:00:01,000\n#{text}\n")
  end
end
