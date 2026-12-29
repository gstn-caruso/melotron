require "test_helper"

class RetiredFilmReviewsTest < ActionDispatch::IntegrationTest
  test "legacy private review and Letterboxd film endpoints are gone" do
    routes = Rails.application.routes
    assert_raises(ActionController::RoutingError) { routes.recognize_path("/titulo/1/resena", method: :patch) }
    %w[get post].each do |method|
      assert_raises(ActionController::RoutingError) { routes.recognize_path("/titulo/1/letterboxd", method: method) }
    end
  end

  test "retired film publication and reading methods are not exposed by the API client" do
    api = LetterboxdApi.new(Profile.new)
    %i[publish film_for reviews comments statistics].each { |method| refute_respond_to api, method }
    assert_respond_to api, :authorization_url
    assert_respond_to api, :connect
  end
end
