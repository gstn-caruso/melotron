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
        post media_discussion_comments_path(**route), params: { feedback: { body: "Un minuto de silencio", profile_id: @luz.id } }
        post media_discussion_comments_path(**route), params: { feedback: { body: "<b>El final</b>", spoilers: "1" } }
      end
      assert_response :see_other
      assert_redirected_to "#{destination}#comunidad"
      entry.rate_by(@ana, "4.5")
      post media_discussion_comments_path(**route), params: { feedback: { rating: "4" } }
      assert_equal 4.0, entry.media_ratings.sole.rating

      sign_in(@luz)
      post media_discussion_comments_path(**route), params: { feedback: { rating: "3" } }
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
      post media_discussion_comments_path(**route), params: { feedback: { rating: "remove" } }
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
      entry.rate_by(@ana, "3.5")
      post media_discussion_comments_path(**route), params: { feedback: { rating: "4.8" } }
      assert_response :see_other
      assert_equal 3.5, entry.media_ratings.sole.rating

      2.times do
        post media_discussion_comments_path(**route), params: { feedback: { rating: "remove" } }
        assert_response :see_other
        assert_empty entry.media_ratings
      end
    end
  end

  test "accepts feedback only from signed-in profiles on available screen titles" do
    route = discussion_route(@movie)
    post media_discussion_comments_path(**route), params: { feedback: { body: "Sin sesión" } }
    assert_redirected_to sign_in_path
    sign_in(@ana)

    post media_discussion_comments_path(**route), params: { feedback: { body: "  " } }
    post media_discussion_comments_path(**route), params: { feedback: { rating: "4.8" } }
    assert_empty @movie.media_comments
    assert_empty @movie.media_ratings

    video = create_item("Entrevista", "video")
    post media_discussion_comments_path(**discussion_route(video)), params: { feedback: { rating: "5" } }
    assert_response :not_found
    @movie.update!(available: false)
    post media_discussion_comments_path(**route), params: { feedback: { body: "Fuera del catálogo" } }
    assert_response :not_found
  end

  test "one composer publishes a comment and whole rating separately or together without changing historical halves" do
    sign_in(@ana)
    [@movie, @series, @episode].each do |entry|
      route = discussion_route(entry)
      destination = entry == @series ? media_collection_path(entry) : media_item_path(entry)
      entry.rate_by(@ana, "3.5")
      entry.rate_by(@luz, "2")
      get destination
      assert_select ".discussion-composer", count: 1 do
        assert_select "textarea[name='feedback[body]']:not([required])"
        assert_select "[data-discussion-stars] input[type=radio]", count: 5
        assert_select "[data-discussion-stars] input[checked]", count: 0
        assert_select ".discussion-saved-rating.sr-only", text: /3,5\/5/
        assert_select ".discussion-legacy-rating", text: "3,5"
        assert_select "input[type=radio][value=remove]", count: 0
      end

      post media_discussion_comments_path(**route), params: { feedback: { body: "Sólo comentario", spoilers: "1" } }
      assert_redirected_to "#{destination}#comunidad"
      assert_equal 3.5, entry.media_ratings.find_by!(profile: @ana).rating
      assert entry.media_comments.find_by!(profile: @ana).spoilers?

      assert_no_difference -> { entry.media_comments.count } do
        post media_discussion_comments_path(**route), params: { feedback: { rating: "4", body: "" } }
      end
      assert_equal 4, entry.media_ratings.find_by!(profile: @ana).rating

      assert_difference -> { entry.media_comments.count }, 1 do
        post media_discussion_comments_path(**route), params: { feedback: { rating: "5", body: "Ambas" } }
      end
      assert_equal 5, entry.media_ratings.find_by!(profile: @ana).rating
      assert_equal 2, entry.media_ratings.find_by!(profile: @luz).rating

      post media_discussion_comments_path(**route), params: { feedback: { rating: "remove" } }
      assert_nil entry.media_ratings.find_by(profile: @ana)
      assert_equal 2, entry.media_ratings.find_by!(profile: @luz).rating
    end
  end

  test "invalid or empty unified feedback does not partially publish or overwrite scores and ignores other profile IDs" do
    sign_in(@ana)
    route = discussion_route(@movie)
    @movie.rate_by(@ana, "3.5")
    @movie.rate_by(@luz, "1")
    [{ rating: "4.5", body: "no" }, { rating: "4", body: "x" * (MediaComment::MAX_LENGTH + 1) },
      { rating: "6", body: "no" }, { body: "  " }].each do |feedback|
      assert_no_difference -> { @movie.media_comments.count } do
        post media_discussion_comments_path(**route), params: { feedback: feedback }
      end
      assert_response :see_other
      assert_equal 3.5, @movie.media_ratings.find_by!(profile: @ana).rating
    end
    post media_discussion_comments_path(**route), params: { feedback: { body: "Mío", rating: "5", profile_id: @luz.id } }
    assert_equal @ana.id, @movie.media_comments.sole.profile_id
    assert_equal 5, @movie.media_ratings.find_by!(profile: @ana).rating
    assert_equal 1, @movie.media_ratings.find_by!(profile: @luz).rating
  end

  test "obsolete public half-rating and comment form contracts no longer accept mutations" do
    sign_in(@ana)
    route = discussion_route(@movie)
    patch "/comunidad/titulo/#{@movie.id}/puntaje", params: { rating: { value: "4.5" } }
    assert_response :not_found
    post media_discussion_comments_path(**route), params: { comment: { body: "Obsoleto" } }
    assert_response :bad_request
    assert_empty @movie.media_comments
    assert_empty @movie.media_ratings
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
