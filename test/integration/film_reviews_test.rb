require "test_helper"

class FilmReviewsTest < ActionDispatch::IntegrationTest
  test "continues Letterboxd reviews and comments in the same view" do
    film = MediaItem.create!(source_key: MediaSource.new.key, relative_path: "Película.mp4", kind: "movie",
      category: "Películas", title: "Película", search_text: "pelicula", scan_token: "test",
      byte_size: 1, file_modified_at: Time.current)
    profile = Profile.create!(name: "Ana")
    post sign_in_path, params: { profile_id: profile.id }

    api = Object.new
    api.define_singleton_method(:film_for) { |_item| { "id" => "film1", "rating" => 4.0 } }
    api.define_singleton_method(:reviews) do |_film_id, cursor:|
      if cursor == "reviews-next"
        { "items" => [{ "id" => "r2", "review" => { "text" => "Siguiente reseña" } }] }
      else
        { "items" => [{ "id" => "r1", "review" => { "text" => "Primera reseña" } }], "next" => "reviews-next" }
      end
    end
    api.define_singleton_method(:comments) do |_review_id, cursor:|
      raise LetterboxdApi::Error, "Error de conexión" if cursor

      { "items" => [{ "comment" => "Primer comentario" }], "next" => "comments-next" }
    end

    with_letterboxd_api(api) do
      get film_letterboxd_path(film)
      assert_response :success
      assert_select ".integration-item", text: /Primera reseña/
      assert_select "a[href*='cursor=']", count: 0
      frame = css_select("turbo-frame[loading=lazy][target=_top]").sole
      get frame["src"], headers: { "Turbo-Frame" => frame["id"] }
      assert_response :success
      assert_select "turbo-frame[id=?] .integration-item", frame["id"], text: /Siguiente reseña/
      assert_select "turbo-frame[src]", count: 0

      get film_letterboxd_path(film, resena: "r1")
      assert_response :success
      assert_select ".integration-item", text: /Primer comentario/
      frame = css_select("turbo-frame[loading=lazy][target=_top]").sole
      assert_includes frame["src"], "resena=r1"
      get frame["src"], headers: { "Turbo-Frame" => frame["id"] }
      assert_response :bad_gateway
      assert_select "turbo-frame[id=?] [role=status]", frame["id"], text: "Error de conexión"
    end
  end

  private

  def with_letterboxd_api(api)
    LetterboxdApi.define_singleton_method(:new) { |_profile| api }
    yield
  ensure
    LetterboxdApi.singleton_class.remove_method(:new)
  end
end
