require "test_helper"
require "zlib"
require_relative "../support/catalog_work_design_png"

class CachedPosterPaletteTest < ActiveSupport::TestCase
  test "only explicit prepare decodes a valid current local poster and stale replacement falls back" do
    source = MediaSource.new
    entry = MediaItem.create!(source_key: source.key, kind: "movie", category: "Películas", title: "Synthetic poster color",
      relative_path: "Fixture/Poster.mp4", search_text: "poster", scan_token: "test", byte_size: 1, file_modified_at: Time.current)
    poster = "#{CommercialPosters.destination(entry)}.png"
    FileUtils.mkdir_p(File.dirname(poster))
    File.binwrite(poster, "\x89PNG\r\n\x1A\n".b + "fixture")
    decoded = 0
    decoder = ->(_bytes, format) { assert_equal "png_pipe", format; decoded += 1; [10, 100, 210].pack("C*") * 256 }
    cache = CachedPosterPalette.new(entry, decoder: decoder)
    assert_nil cache.palette
    assert_equal 0, decoded
    assert_equal "ocean", cache.prepare
    assert_equal 1, decoded
    assert_equal "ocean", cache.palette
    assert_equal 1, decoded
    [nil, 1, [], "scalar", {"palette"=>"ocean"}].each do |invalid|
      File.write(cache.send(:destination), JSON.generate(invalid))
      assert_nil cache.palette
    end
    assert_equal "ocean", cache.prepare
    assert_equal 2, decoded
    previous = ENV["MELOTRON_POSTER_PALETTE_ENABLED"]
    ENV["MELOTRON_POSTER_PALETTE_ENABLED"] = "1"
    %w[feudal_japan digital_network].each do |template|
      style = CatalogBackgroundStyle.new(template, "dusk")
      classes = CatalogWorkBackground.new(theme: "drama", style: style, kind: :saga, poster_entry: entry).classes
      assert_includes classes, "movie-scene--#{template.tr('_','-')}"
      assert_includes classes, "movie-palette--dusk"
      refute_includes classes, "movie-palette--ocean"
    end
    File.binwrite(poster, "\x89PNG\r\n\x1A\n".b + "replaced")
    assert_nil cache.palette
    assert_equal 2, decoded
  ensure
    ENV["MELOTRON_POSTER_PALETTE_ENABLED"] = previous if defined?(previous)
    FileUtils.rm_f(poster) if poster
    FileUtils.rm_f(cache.send(:destination)) if cache
  end
  test "initial task reports without decode and prepares only its explicit missing batch" do
    source = MediaSource.new
    entries = 2.times.map do |number|
      MediaItem.create!(source_key: source.key, kind: "movie", category: "Películas", title: "Palette #{number}",
        relative_path: "Fixture/#{number}.mp4", search_text: "palette", scan_token: "test", byte_size: 1, file_modified_at: Time.current)
    end
    paths = entries.map do |entry|
      path = "#{CommercialPosters.destination(entry)}.png"
      FileUtils.mkdir_p(File.dirname(path))
      header = [32, 48, 8, 2, 0, 0, 0].pack("NNC5")
      scanline = "\0".b + [38, 100, 180].pack("C*") * 32
      bytes = "\x89PNG\r\n\x1a\n".b + CatalogWorkDesignPng.chunk("IHDR", header) +
        CatalogWorkDesignPng.chunk("IDAT", Zlib::Deflate.deflate(scanline * 48)) + CatalogWorkDesignPng.chunk("IEND", "".b)
      File.binwrite(path, bytes)
      path
    end
    task = PosterPaletteBackfill.new(source)
    assert_equal({ cached: 0, missing: 2, prepared: 0, failed: 0 }, task.call)
    assert_equal({ cached: 0, missing: 2, prepared: 1, failed: 0 }, task.call(apply: true, limit: 1))
    assert_equal({ cached: 1, missing: 1, prepared: 1, failed: 0 }, task.call(apply: true, limit: 1))
    assert_equal({ cached: 2, missing: 0, prepared: 0, failed: 0 }, task.call)
    assert_equal ["ocean", "ocean"], entries.map { |entry| CachedPosterPalette.new(entry).palette }
  ensure
    Array(paths).each { |path| FileUtils.rm_f(path) }
    Array(entries).each { |entry| FileUtils.rm_f(CachedPosterPalette.new(entry).send(:destination)) }
  end

end
