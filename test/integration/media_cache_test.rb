require "test_helper"
require "tmpdir"

class MediaCacheTest < ActionDispatch::IntegrationTest
  setup do
    @original_cache = Rails.cache
    @original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @web_cache = ActiveSupport::Cache::MemoryStore.new
    Rails.cache = @web_cache
    @root = Pathname(Dir.mktmpdir)
    ENV["MELOTRON_MEDIA_SOURCE"] = @root.to_s
    @source = MediaSource.new
    @video = @root.join("Faro.mp4")
    @video.binwrite("some video bytes")
    @root.join("Faro.png").binwrite("cover")
    @root.join("Faro.es.vtt").write("WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nHola\n")
    LibraryScan.new(@source).call
    @item = MediaItem.in_source(@source).sole
    @item.create_file_metadata!(byte_size: @item.byte_size, file_modified_at: @item.file_modified_at,
      data: { "format" => { "duration" => "1" } })
    post sign_in_path, params: { profile_id: Profile.create!(name: "Julia").id }
  end

  teardown do
    Rails.cache = @original_cache
    ENV["MELOTRON_MEDIA_SOURCE"] = @original_source
    FileUtils.remove_entry(@root) if @root
  end

  test "caches read responses and keeps playback tracks and file ranges separate" do
    assert_equal 0, cache_hits { get media_playback_path(@item) }
    assert_equal 1.0, response.parsed_body.fetch("duration")
    assert_equal 1, cache_hits { get media_playback_path(@item) }
    get media_playback_path(@item, pista: 9)
    assert_empty response.parsed_body.fetch("variants")

    assert_equal 0, cache_hits { get media_status_path(@item) }
    assert_equal 1, cache_hits { get media_status_path(@item) }
    assert_equal 0, cache_hits { post prepare_media_path(@item), as: :json }
    assert_equal({ "status" => "ready" }, response.parsed_body)

    range = { "Range" => "bytes=2-6" }
    assert_equal 0, cache_hits { get media_stream_path(@item), headers: range }
    assert_equal 1, cache_hits { get media_stream_path(@item), headers: range }
    assert_response :partial_content
    assert_equal "bytes 2-6/16", response.headers["Content-Range"]
    assert_equal @video.binread.byteslice(2, 5), response.body.b
    get media_stream_path(@item)
    assert_equal @video.binread, response.body.b

    [media_art_path(@item), media_subtitle_path(@item, "file-0")].each do |path|
      assert_equal 0, cache_hits { get path }
      assert_response :success
      content = response.body
      assert_equal 1, cache_hits { get path }
      assert_equal content, response.body
    end

    assert_equal 0, cache_hits { get media_adapted_stream_path(@item, "mp4-copy") }
    assert_response :not_found
    open_session do |guest|
      guest.get media_playback_path(@item)
      guest.assert_redirected_to sign_in_path
    end
  end

  test "invalidates media reads when the catalog is reindexed in another process" do
    get media_playback_path(@item)
    assert_equal 1.0, response.parsed_body.fetch("duration")
    @item.file_metadata.update!(data: { "format" => { "duration" => "2" } })
    get media_playback_path(@item)
    assert_equal 1.0, response.parsed_body.fetch("duration")

    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    Rails.cache.write("before-scan", true)
    LibraryScan.new(@source).call
    assert_nil Rails.cache.read("before-scan")
    Rails.cache = @web_cache

    assert_equal 0, cache_hits { get media_playback_path(@item) }
    assert_equal 2.0, response.parsed_body.fetch("duration")
    get media_status_path(@item)
    assert_response :success
    @video.delete
    get media_status_path(@item)
    assert_response :not_found
  end

  test "HEAD preserves Rack semantics without populating cache" do
    assert_equal 0, cache_hits { head media_stream_path(@item) }
    assert_response :success
    assert_equal @video.size.to_s, response.headers["Content-Length"]
    assert_empty response.body
  end

  test "unsatisfiable ranges return 416 without populating cache" do
    assert_equal 0, cache_hits { get media_stream_path(@item), headers: { "Range" => "bytes=999-1000" } }
    assert_response 416
    assert_equal "bytes */#{@video.size}", response.headers["Content-Range"]
  end

  test "large files stream without caching and small ranges remain cacheable" do
    @video.binwrite("x" * (1.megabyte + 1))
    2.times do
      assert_equal 0, cache_hits { get media_stream_path(@item) }
      assert_response :success
      assert_equal @video.size, response.body.bytesize
    end

    headers = { "Range" => "bytes=1-8" }
    assert_equal 0, cache_hits { get media_stream_path(@item), headers: headers }
    assert_equal 1, cache_hits { get media_stream_path(@item), headers: headers }
    assert_response :partial_content
    assert_equal "xxxxxxxx", response.body
  end

  test "a changed file produces a new cache entry even before reindexing" do
    assert_equal 0, cache_hits { get media_stream_path(@item) }
    assert_equal 1, cache_hits { get media_stream_path(@item) }
    @video.binwrite("new video bytes")
    assert_equal 0, cache_hits { get media_stream_path(@item) }
    assert_equal @video.binread, response.body.b
  end

  private

  def cache_hits
    hits = 0
    subscriber = ->(_name, _started, _finished, _id, payload) { hits += 1 if payload[:hit] }
    ActiveSupport::Notifications.subscribed(subscriber, "cache_read.active_support") { yield }
    hits
  end
end
