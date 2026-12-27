require "test_helper"

class MediaDiscussionsTest < ActionDispatch::IntegrationTest
  setup do
    @source_key = MediaSource.new.key
    @ana = Profile.create!(name: "Ana", avatar: "fox")
    @luz = Profile.create!(name: "Luz", avatar: "cat")
    @movie = create_item("Faro", "movie")
    @series = MediaCollection.create!(source_key: @source_key, relative_path: "Series/Órbita", kind: "series",
      category: "Series", title: "Órbita", search_text: "orbita", scan_token: "test")
    @episode = create_item("Despegue", "episode", media_collection: @series)
  end

  test "profiles independently comment and change ratings on movies, series and episodes" do
    @ana.media_activities.create!(media_item: @movie, rating: 5, review: "Reseña privada", completed: true)

    [@movie, @series, @episode].each do |entry|
      route = discussion_route(entry)
      destination = entry == @series ? media_collection_path(entry) : media_item_path(entry)
      sign_in(@ana)
      assert_difference -> { entry.media_comments.count }, 2 do
        post media_discussion_comments_path(**route), params: { comment: { body: "Un minuto de silencio", profile_id: @luz.id } }
        post media_discussion_comments_path(**route), params: { comment: { body: "<b>El final</b>", spoilers: "1" } }
      end
      assert_response :see_other
      assert_redirected_to "#{destination}#comunidad"
      patch rate_media_discussion_path(**route), params: { rating: { value: "4.5" } }
      patch rate_media_discussion_path(**route), params: { rating: { value: "4" } }
      assert_equal 4.0, entry.media_ratings.sole.rating

      sign_in(@luz)
      patch rate_media_discussion_path(**route), params: { rating: { value: "3" } }
      get destination
      assert_response :success
      assert_select ".discussion-average strong", text: "3,5/5"
      assert_select ".discussion-average span", text: "2 puntajes"
      assert_select ".discussion-author strong", text: "Ana", count: 2
      assert_select ".discussion-author form", count: 0
      assert_select ".discussion-list details:not([open]) p", text: "<b>El final</b>"
      assert_select ".discussion-list details b", count: 0
      assert_select "#resena textarea", count: 0

      comment = entry.media_comments.first
      delete media_discussion_comment_path(**route, comment_id: comment.id)
      assert_response :not_found
      patch rate_media_discussion_path(**route), params: { rating: { value: "" } }
      assert_equal 4.0, entry.media_ratings.sole.rating

      sign_in(@ana)
      delete media_discussion_comment_path(**route, comment_id: comment.id)
      assert_response :see_other
      assert_equal 1, entry.media_comments.count
    end
  end

  test "invalid ratings leave the saved rating unchanged and removing a rating is idempotent" do
    sign_in(@ana)
    [@movie, @series, @episode].each do |entry|
      route = discussion_route(entry)
      patch rate_media_discussion_path(**route), params: { rating: { value: "3.5" } }
      patch rate_media_discussion_path(**route), params: { rating: { value: "4.8" } }
      assert_response :see_other
      assert_equal 3.5, entry.media_ratings.sole.rating

      2.times do
        patch rate_media_discussion_path(**route), params: { rating: { value: "" } }
        assert_response :see_other
        assert_empty entry.media_ratings
      end
    end
  end

  test "accepts feedback only from signed-in profiles on available screen titles" do
    route = discussion_route(@movie)
    post media_discussion_comments_path(**route), params: { comment: { body: "Sin sesión" } }
    assert_redirected_to sign_in_path
    sign_in(@ana)

    post media_discussion_comments_path(**route), params: { comment: { body: "  " } }
    patch rate_media_discussion_path(**route), params: { rating: { value: "4.8" } }
    assert_empty @movie.media_comments
    assert_empty @movie.media_ratings

    video = create_item("Entrevista", "video")
    patch rate_media_discussion_path(**discussion_route(video)), params: { rating: { value: "5" } }
    assert_response :not_found
    @movie.update!(available: false)
    post media_discussion_comments_path(**route), params: { comment: { body: "Fuera del catálogo" } }
    assert_response :not_found
  end

  private

  def create_item(title, kind, **attributes)
    MediaItem.create!(source_key: @source_key, relative_path: "#{title}.mp4", kind: kind, category: "Catálogo",
      title: title, search_text: MediaText.normalize(title), scan_token: "test", byte_size: 1,
      file_modified_at: Time.current, **attributes)
  end

  def discussion_route(entry)
    { tipo: (entry == @series ? "serie" : "titulo"), id: entry.id }
  end

  def sign_in(profile)
    post sign_in_path, params: { profile_id: profile.id }
    assert_redirected_to catalog_home_path
  end
end
