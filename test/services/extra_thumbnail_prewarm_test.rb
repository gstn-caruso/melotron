require "test_helper"

class ExtraThumbnailPrewarmTest < ActiveSupport::TestCase
  test "first frame uses no seek or audio, never reuses old artwork, and rejects stale input" do
    source = MediaSource.new
    entry = MediaItem.create!(source_key: source.key, kind: "episode", title: "Extra",
      category: "Anime", relative_path: "Anime/Fixture/Extra/opening.mp4", search_text: "fixture",
      byte_size: 1, file_modified_at: Time.current, scan_token: "test")
    files = MediaFiles.new(entry, source)
    legacy = files.send(:artifact_path, "art.webp")
    expected = files.send(:artifact_path, MediaFiles::EXTRA_FRAME_CACHE)
    FileUtils.mkdir_p(legacy.dirname)
    File.binwrite(legacy, "RIFF\x00\x00\x00\x00WEBP".b)
    arguments = []
    files.define_singleton_method(:original) { "/fixture/read-only.mp4" }
    files.define_singleton_method(:current_original?) { |_revision| true }
    files.define_singleton_method(:ffmpeg) do |*args, timeout: nil|
      arguments << args
      frame_size = MediaFiles::EXTRA_FRAME_BYTES
      black = "\x00".b * frame_size
      useful = ("\x32\xC0".b * (frame_size / 2))
      File.binwrite(args.last, black + useful)
    end
    files.define_singleton_method(:extract_webp) do |*args, timeout: nil|
      arguments << args
      File.binwrite(args.last, "RIFF\x00\x00\x00\x00WEBP".b)
    end
    assert_nil files.cached_extra_thumbnail
    assert_equal expected, files.prewarm_extra_thumbnail
    assert_equal expected, files.prewarm_extra_thumbnail
    assert_equal 2, arguments.size
    sample, args = arguments
    assert_equal "10", sample[sample.index("-t") + 1]
    assert_equal "20", sample[sample.index("-frames:v") + 1]
    assert_includes args[args.index("-vf") + 1], "select=eq(n\\,1)"
    refute_includes args, "-ss"
    assert_includes args, "-an"
    assert_equal "0:V:0", args[args.index("-map") + 1]
    assert_equal "1", args[args.index("-frames:v") + 1]
    FileUtils.rm_f(expected)
    checks = 0
    files.define_singleton_method(:current_original?) { |_revision| checks += 1; checks == 1 }
    assert_nil files.prewarm_extra_thumbnail
    assert_nil files.cached_extra_thumbnail
    # Even when sampling finds no useful frame, fallback remains bounded.
    files.define_singleton_method(:current_original?) { |_revision| true }
    files.define_singleton_method(:ffmpeg) do |*args, timeout: nil|
      arguments << args
      File.binwrite(args.last, "\x00".b * MediaFiles::EXTRA_FRAME_BYTES)
    end
    assert_equal expected, files.prewarm_extra_thumbnail
    fallback = arguments.last
    assert_equal "10", fallback[fallback.index("-t") + 1]
    refute_includes fallback[fallback.index("-vf") + 1], "select="

  ensure
    FileUtils.rm_f([legacy, expected, ("#{expected}.lock" if expected)].compact)
  end

  test "synthetic dark lead selects a visible frame while all-black keeps the literal first frame" do
    Dir.mktmpdir("extra-visual-fixture") do |root|
      source = MediaSource.new(location: root)
      folder = Pathname(root).join("Anime/Fixture/Extra")
      folder.mkpath
      lead = folder.join("lead.mp4")
      black = folder.join("black.mp4")
      assert system("ffmpeg", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "color=c=black:s=96x54:r=10:d=1",
        "-f", "lavfi", "-i", "testsrc2=s=96x54:r=10:d=2", "-filter_complex", "[0:v][1:v]concat=n=2:v=1:a=0",
        "-an", "-c:v", "mpeg4", lead.to_s)
      assert system("ffmpeg", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "color=c=black:s=96x54:r=10:d=1",
        "-an", "-c:v", "mpeg4", black.to_s)
      artifacts = []
      [lead, black].each_with_index do |path, index|
        stat = path.stat
        item = MediaItem.create!(source_key: source.key, kind: "episode", title: "Extra #{index}",
          category: "Anime", relative_path: path.relative_path_from(Pathname(root)).to_s, search_text: "fixture",
          byte_size: stat.size, file_modified_at: stat.mtime.floor(6), scan_token: "test")
        files = MediaFiles.new(item, source)
        artifact = files.prewarm_extra_thumbnail
        assert artifact, "expected a generated cached frame"
        artifacts.concat([artifact, "#{artifact}.lock"])
        grayscale = IO.popen(["ffmpeg", "-loglevel", "error", "-i", artifact.to_s, "-frames:v", "1", "-vf", "scale=96:54,format=gray", "-f", "rawvideo", "pipe:1"], "rb", &:read)
        assert_equal MediaFiles::EXTRA_FRAME_BYTES, grayscale.bytesize
        assert_equal index.zero?, files.send(:useful_extra_frame?, grayscale)
        assert_equal stat.size, path.size
        assert_equal stat.mtime, path.mtime
      end
    ensure
      FileUtils.rm_f(artifacts || [])
    end
  end

  test "only selected visible saga extras are warmed, with bounded attempts and no ordinary episode or OVA" do
    source = MediaSource.new
    saga = CatalogSaga.create!(source_key: source.key, root_path: "Anime/Fixture", title: "Fixture")
    entries = %w[extra extra extra extra ova episode].each_with_index.map do |role, index|
      item = MediaItem.create!(source_key: source.key, kind: "episode", title: "Item #{index}",
        category: "Anime", relative_path: "Anime/Fixture/#{index}.mp4", search_text: "fixture",
        byte_size: 1, file_modified_at: Time.current, scan_token: "test")
      saga.members.create!(media_item: item, role: role, evidence: "manual", decision: (index == 3 ? "excluded" : "included"))
      item
    end
    cached = [entries[0].id]
    called = []
    factory = lambda do |entry, _source|
      files = Object.new
      files.define_singleton_method(:cached_extra_thumbnail) { cached.include?(entry.id) }
      files.define_singleton_method(:prewarm_extra_thumbnail) { called << entry.id; cached << entry.id }
      files
    end
    prewarm = ExtraThumbnailPrewarm.new(source: source, files: factory)
    assert_equal [1, 1, 0, 1], prewarm.call(saga_id: saga.id, limit: 1).to_h.values
    assert_equal [entries[1].id], called
    assert_raises(ArgumentError) { prewarm.call(saga_id: saga.id, limit: 21) }
    assert_equal 1, called.size
  end
end
