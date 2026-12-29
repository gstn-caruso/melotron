require "test_helper"
require "tmpdir"

class MovieSlugTest < ActionDispatch::IntegrationTest
  setup do
    @old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @library = Dir.mktmpdir("movie-slugs")
    ENV["MELOTRON_MEDIA_SOURCE"] = @library
    @source = MediaSource.new
    @profile = Profile.create!(name: "Slug reader")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_source
    FileUtils.rm_rf(@library)
  end

  test "scan publishes stable readable movie links and legacy numeric redirect preserves context" do
    path = add_file("Películas/Órbita de la Tierra (2001).mp4")
    add_file("Series/Synthetic/S01E01.mp4")
    LibraryScan.new(@source).call
    movie = MediaItem.in_source(@source).find_by!(kind: "movie")
    episode = MediaItem.in_source(@source).find_by!(kind: "episode")
    assert_equal "orbita-de-la-tierra", movie.movie_slug
    assert_equal "/peliculas/orbita-de-la-tierra", media_item_path(movie)
    assert_equal "/titulo/#{episode.id}", media_item_path(episode)

    get browse_path(tipo: "movies")
    assert_response :success
    assert_select 'a.media-card[href=?]', media_item_path(movie), count: 1
    get media_item_path(movie)
    assert_response :success
    get legacy_media_item_path(movie, reproducir: 1, lista: "movies")
    assert_redirected_to media_item_path(movie, reproducir: 1, lista: "movies")
    get media_item_path(episode)
    assert_response :success

    # Profile and media-operation identifiers remain anchored to the same row.
    post favorite_media_path(movie), params: { favorite: true }
    assert_redirected_to media_item_path(movie)
    movie.update!(title: "Retitled")
    path.write("updated synthetic")
    LibraryScan.new(@source).call
    assert_equal "orbita-de-la-tierra", movie.reload.movie_slug
    get media_item_path(movie)
    assert_response :success
    assert @profile.media_activities.find_by(media_item_id: movie.id).favorite?
  end

  test "source scoped collisions and unavailable slugs cannot resolve another media" do
    first = movie("Twin", 2000, "one", available: false)
    second = movie("Twin", 2001, "two")
    third = movie("Twin", 2001, "three")
    fourth = movie("東京", 2020, "four")
    fifth = movie("東京", 2020, "five")
    underscore = movie("A_B ___ C", 2002, "underscore")
    assert_equal "a-b-c", underscore.movie_slug
    assert MovieSlug.valid?(underscore.movie_slug)
    other_source = movie("Twin", 2000, "elsewhere", source_key: "foreign")
    assert_equal %w[twin twin-2001 twin-2001-2 pelicula-2020 pelicula-2020-2],
      [first, second, third, fourth, fifth].map(&:movie_slug)
    assert_equal first.movie_slug, other_source.movie_slug
    get movie_path(first.movie_slug)
    assert_response :not_found
    get movie_path(second.movie_slug)
    assert_response :success
    assert_select "h1", text: "Twin"
    get movie_path(second.movie_slug, id: third.id)
    assert_response :success
    get legacy_media_item_path(first, slug: second.movie_slug)
    assert_response :not_found
    get movie_path("absent")
    assert_response :not_found
    get legacy_media_item_path(first)
    assert_response :not_found
    get legacy_media_item_path(other_source)
    assert_response :not_found
  end

  private

  def add_file(relative)
    path = Pathname(@library).join(relative)
    path.dirname.mkpath
    path.write("synthetic")
    path
  end

  def movie(title, year, path, **options)
    MediaItem.create!({ source_key: @source.key, kind: "movie", category: "Películas",
      title: title, year: year, relative_path: "#{path}.mp4", search_text: title,
      scan_token: "slug-test", byte_size: 1, file_modified_at: Time.current }.merge(options))
  end
end
