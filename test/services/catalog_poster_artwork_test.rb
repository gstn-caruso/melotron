require "test_helper"
require "zlib"
require_relative "../support/catalog_work_design_png"

class CatalogPosterArtworkTest < ActiveSupport::TestCase
  setup do
    @film = movie("Amber poster")
    @other = movie("Ocean poster")
    @paths = []
  end

  teardown { @paths.each { |path| FileUtils.rm_f(path) } }

  test "bounded local RGB decode samples actual cached image, no media access, reuse exact snapshot" do
    cache(@film, [190, 130, 35])
    snapshot = CatalogPosterArtwork.new.snapshot(@film)
    assert_equal "amber", snapshot.fetch("palette")
    assert_equal "item:#{@film.id}", snapshot.fetch("reference")
    assert_equal snapshot.slice("digest", "reference"), CatalogPosterArtwork.new.fingerprint(@film)
    fake = ->(*) { flunk "identical image must not decode again" }
    assert_equal snapshot, CatalogPosterArtwork.new(decoder: fake).snapshot(@film, previous: snapshot)
  end

  test "saga samples manually selected canonical poster and changes when representative changes" do
    cache(@film, [190, 130, 35])
    cache(@other, [38, 100, 180])
    saga = CatalogSaga.create!(source_key: @film.source_key, title: "Synthetic saga", root_path: "Saga")
    first = saga.members.create!(media_item: @film, role: "movie", evidence: "manual")
    second = saga.members.create!(media_item: @other, role: "movie", evidence: "manual")
    saga.update!(manual_cover_reference: first.reference)
    initial = CatalogPosterArtwork.new.snapshot(saga)
    assert_equal "amber", initial.fetch("palette")
    saga.update!(manual_cover_reference: second.reference)
    updated = CatalogPosterArtwork.new.snapshot(saga.reload, previous: initial)
    assert_equal "ocean", updated.fetch("palette")
    assert_equal second.reference, updated.fetch("reference")
    refute_equal initial.fetch("identity"), updated.fetch("identity")
  end

  test "no valid cached poster or missing explicit manual artwork fails closed" do
    assert_nil CatalogPosterArtwork.new.snapshot(@film)
    cache(@film, [190, 130, 35])
    @film.update!(manual_metadata: { "artwork" => "d" * 64 })
    assert_nil CatalogPosterArtwork.new.snapshot(@film)
  end

  test "actual prepare job only stages enabled pilot, reuses same snapshot and token without calling provider" do
    cache(@film, [190, 130, 35])
    cache(@other, [38, 100, 180])
    source_key = @film.source_key
    reference = "item:#{@film.id}"
    settings = { "MELOTRON_CATALOG_BACKGROUND_ENABLED" => "1", "MELOTRON_WORK_DESIGN_ENABLED" => "1",
      "MELOTRON_WORK_DESIGN_SOCKET" => "/tmp/test-disabled-transport.sock", "MELOTRON_WORK_DESIGN_PILOT" => reference }
    previous = settings.keys.to_h { |key| [key, ENV[key]] }
    settings.each { |key, value| ENV[key] = value }
    PrepareCatalogBackgroundJob.perform_now(source_key, "item:#{@other.id}")
    assert_empty CatalogWorkDesign.all
    PrepareCatalogBackgroundJob.perform_now(source_key, reference)
    plan = CatalogWorkDesign.find_by!(reference: reference)
    assert_equal "pending", plan.generation_state
    assert_equal "amber", plan.poster_snapshot.fetch("palette")
    token = plan.request_token
    PrepareCatalogBackgroundJob.perform_now(source_key, reference)
    assert_equal token, plan.reload.request_token
    assert_equal 1, CatalogWorkDesign.count
    ENV["MELOTRON_CATALOG_BACKGROUND_ENABLED"] = "0"
    assert_no_changes -> { plan.reload.attributes } do
      PrepareCatalogBackgroundJob.perform_now(source_key, reference)
    end
  ensure
    previous&.each { |key, value| ENV[key] = value }
  end

  private

  def movie(title)
    MediaItem.create!(source_key: MediaSource.new.key, kind: "movie", title: title, category: "Películas",
      relative_path: "#{title}.mp4", search_text: title, scan_token: "test", byte_size: 20, file_modified_at: Time.current)
  end

  def cache(film, rgb)
    path = "#{CommercialPosters.destination(film)}.png"
    FileUtils.mkdir_p(File.dirname(path))
    @paths << path
    header = [32, 48, 8, 2, 0, 0, 0].pack("NNC5")
    scanline = "\0".b + rgb.pack("C*") * 32
    bytes = "\x89PNG\r\n\x1a\n".b + CatalogWorkDesignPng.chunk("IHDR", header) +
      CatalogWorkDesignPng.chunk("IDAT", Zlib::Deflate.deflate(scanline * 48)) + CatalogWorkDesignPng.chunk("IEND", "".b)
    File.binwrite(path, bytes)
  end
end
