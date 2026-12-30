require "test_helper"
require "tmpdir"

class SeriesSlugTest < ActionDispatch::IntegrationTest
  setup do
    @old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("series-slug")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    @profile = Profile.create!(name: "Slug reader")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_source
    FileUtils.rm_rf(@root)
  end

  test "scan and direct creation publish stable canonical series links with legacy query and playback return" do
    file = add_file("Series/Órbita/S01E01.mp4")
    add_file("Música/Synthetic/01 - Song.mp3")
    LibraryScan.new(@source).call
    series = MediaCollection.in_source(@source).find_by!(kind: "series")
    album = MediaCollection.in_source(@source).find_by!(kind: "album")
    episode = series.available_items.sole
    assert_equal "orbita", series.series_slug
    assert_equal "/series/orbita", media_collection_path(series)
    assert_nil album.series_slug
    assert_equal "/coleccion/#{album.id}", media_collection_path(album)

    get browse_path(tipo: "series")
    assert_response :success
    assert_select "a.media-card[href=?]", media_collection_path(series), minimum: 1
    get legacy_media_collection_path(series, temporada: "1")
    assert_redirected_to media_collection_path(series, temporada: "1")
    follow_redirect!
    assert_response :success
    assert_select ".episode-row .episode-play[href=?]", media_item_path(episode, reproducir: 1, desde_serie: 1, temporada: "1")
    get media_item_path(episode, reproducir: 1, desde_serie: 1, temporada: "1")
    assert_select ".video-back[href=?]", media_collection_path(series, temporada: "1", anchor: "episode-#{episode.id}")

    post favorite_collection_path(series), params: { favorite: true }
    assert_redirected_to media_collection_path(series)
    assert @profile.collection_favorites.exists?(media_collection: series)
    series.update!(title: "Otro título")
    file.write("updated synthetic")
    LibraryScan.new(@source).call
    assert_equal "orbita", series.reload.series_slug
    get media_collection_path(series)
    assert_response :success
    get media_collection_path(album)
    assert_response :success
  end

  test "unique source scoped slugs remain reserved when unavailable and never resolve foreign albums" do
    first = collection("Twin", 2000, "one", available: false)
    second = collection("Twin", 2001, "two")
    third = collection("Twin", 2001, "three")
    fourth = collection("東京", 2020, "four")
    fifth = collection("東京", 2020, "five")
    underscore = collection("A_B ___ C", 2002, "underscore")
    foreign = collection("Twin", 2000, "foreign", source_key: "foreign")
    oad = collection("OAD Archive", 2013, "oad", distribution: "oad", distribution_source_url: "https://example.test/oad")
    assert_equal %w[twin twin-2001 twin-2001-2 serie-2020 serie-2020-2 a-b-c], [first, second, third, fourth, fifth, underscore].map(&:series_slug)
    assert_equal first.series_slug, foreign.series_slug
    assert_equal "/series/oad-archive", media_collection_path(oad)
    get series_path(first.series_slug)
    assert_response :not_found
    get series_path(second.series_slug, id: third.id)
    assert_response :success
    get legacy_media_collection_path(first, slug: second.series_slug)
    assert_response :not_found
    get legacy_media_collection_path(foreign)
    assert_response :not_found
    get series_path("absent")
    assert_response :not_found
    get series_path(oad.series_slug)
    assert_response :success
    # Compatibility for a missed/upgraded legacy record without a slug.
    oad.update_columns(series_slug: nil)
    assert_equal "/coleccion/#{oad.id}", media_collection_path(oad)
    get media_collection_path(oad)
    assert_response :success
    SeriesSlug.assign_missing!(MediaCollection.where(source_key: @source.key))
    assert_equal "oad-archive", oad.reload.series_slug
  end

  private

  def add_file(relative)
    path = Pathname(@root).join(relative)
    path.dirname.mkpath
    path.write("synthetic")
    path
  end

  def collection(title, year, path, **options)
    MediaCollection.create!({ source_key: @source.key, kind: "series", category: "Series", title: title,
      year: year, relative_path: "Series/#{path}", search_text: title, scan_token: "series-slug" }.merge(options))
  end
end
