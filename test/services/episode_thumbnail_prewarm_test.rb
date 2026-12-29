require "test_helper"
require "tmpdir"

class EpisodeThumbnailPrewarmTest < ActiveSupport::TestCase
  test "prewarms a bounded selected season, skips cached, counts failures and leaves other seasons untouched" do
    source = MediaSource.new
    series = MediaCollection.create!(source_key: source.key, kind: "series", category: "Anime", title: "Serie",
      relative_path: "Anime/Test", search_text: "serie", scan_token: "test")
    entries = [1, 1, 1, 1, 2].each_with_index.map do |season, index|
      MediaItem.create!(source_key: source.key, kind: "episode", category: "Anime", title: "Episodio #{index + 1}",
        media_collection: series, season: season, episode: index + 1, relative_path: "Anime/Test/E#{index + 1}.mp4",
        search_text: "episodio", byte_size: 1, file_modified_at: Time.current, scan_token: "test")
    end
    cached = [entries[0].id]
    called = []
    factory = lambda do |entry, _source|
      files = Object.new
      files.define_singleton_method(:cached_thumbnail) { cached.include?(entry.id) }
      files.define_singleton_method(:prewarm_thumbnail) do
        called << entry.id
        raise MediaSource::Unavailable, "test" if entry.id == entries[1].id
        cached << entry.id
      end
      files
    end
    service = EpisodeThumbnailPrewarm.new(source: source, files: factory)
    result = service.call(series_id: series.id, season: "1", limit: 2)
    assert_equal [1, 1, 1, 1], result.to_h.values
    assert_equal [entries[1].id, entries[2].id], called
    assert_raises(ArgumentError) { service.call(series_id: series.id, season: "missing", limit: 1) }
    assert_raises(ArgumentError) { service.call(series_id: series.id, season: "1", limit: 21) }
    assert_equal 2, called.size
  end

  test "prewarm writes only a cache thumbnail from a synthetic video with matching file revision" do
    Dir.mktmpdir("episode-thumbnail") do |root|
      source = MediaSource.new(location: root)
      FileUtils.mkdir_p(File.join(root, "Anime/Test"))
      relative = "Anime/Test/probe.mp4"
      path = File.join(root, relative)
      assert system("ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "color=c=blue:s=96x54:d=1",
        "-an", "-c:v", "mpeg4", path, out: File::NULL, err: File::NULL)
      stat = File.stat(path)
      series = MediaCollection.create!(source_key: source.key, kind: "series", category: "Anime", title: "Prueba",
        relative_path: "Anime/Test", search_text: "prueba", scan_token: "test")
      entry = MediaItem.create!(source_key: source.key, kind: "episode", category: "Anime", title: "Prueba",
        media_collection: series, season: 1, episode: 1, relative_path: relative, byte_size: stat.size,
        file_modified_at: stat.mtime.floor(6), search_text: "prueba", scan_token: "test")
      cache = MediaFiles.new(entry, source).send(:artifact_path, "backdrop.webp")
      assert_equal 1, EpisodeThumbnailPrewarm.new(source: source).call(series_id: series.id, season: "1", limit: 1).generated
      assert_equal "WEBP", File.binread(cache, 12).byteslice(8, 4)
      assert_equal 1, EpisodeThumbnailPrewarm.new(source: source).call(series_id: series.id, season: "1", limit: 1).cached
      assert_equal stat.size, File.size(path)
      assert_equal stat.mtime, File.mtime(path)
      entry.update!(file_modified_at: stat.mtime.floor(6) - 1.hour)
      stale_cache = MediaFiles.new(entry, source).send(:artifact_path, "backdrop.webp")
      assert_equal 1, EpisodeThumbnailPrewarm.new(source: source).call(series_id: series.id, season: "1", limit: 1).failed
      refute File.exist?(stale_cache)
    ensure
      FileUtils.rm_f([cache, "#{cache}.lock"]) if cache
    end
  end

end
