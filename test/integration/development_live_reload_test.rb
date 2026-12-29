require "test_helper"

class DevelopmentLiveReloadTest < ActionDispatch::IntegrationTest
  test "normal test requests do not load the development reload client or route" do
    get root_path
    assert_response :success
    assert_select "script[src*='hotwire-livereload']", count: 0
    refute defined?(Hotwire::Livereload)
    assert_not Rails.application.routes.routes.any? { |route| route.path.spec.to_s.include?("hotwire-livereload") }
  end
end
