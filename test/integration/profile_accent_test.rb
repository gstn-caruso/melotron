require "test_helper"

class ProfileAccentTest < ActionDispatch::IntegrationTest
  test "uses the current avatar color until the profile saves a custom color" do
    profile = Profile.create!(name: "Luz", avatar: "fox")
    another_profile = Profile.create!(name: "Sol", avatar: "cat")
    post sign_in_path, params: { profile_id: profile.id }

    get profiles_path
    assert_select "html[style*='--accent: #c7744e']"
    assert_select "input[type=color][name=accent_color][value='#c7744e']"
    assert_select "button[name=reset]", count: 0

    patch avatar_profiles_path, params: { avatar: "frog" }
    follow_redirect!
    assert_select "html[style*='--accent: #7c9f65']"

    patch accent_profiles_path, params: { accent_color: "#002244" }
    assert_redirected_to profiles_path
    follow_redirect!
    assert_select "html[style*='--accent: #002244'][style*='--on-accent: #fff']"
    assert_select "input[type=color][value='#002244']"
    assert_select "button[name=reset]"

    patch avatar_profiles_path, params: { avatar: "robot" }
    follow_redirect!
    assert_select "html[style*='--accent: #002244']"

    post sign_in_path, params: { profile_id: another_profile.id }
    get profiles_path
    assert_select "html[style*='--accent: #c97d9d']"

    post sign_in_path, params: { profile_id: profile.id }
    get favorites_path
    assert_select "html[style*='--accent: #002244']"

    patch accent_profiles_path, params: { reset: "1", accent_color: "#002244" }
    follow_redirect!
    assert_nil profile.reload.accent_color
    assert_select "html[style*='--accent: #6b92c8']"
    assert_select "input[type=color][value='#6b92c8']"
  end

  test "rejects invalid colors and changes from signed-out visitors" do
    profile = Profile.create!(name: "Luz", accent_color: "#AABBCC")
    patch accent_profiles_path, params: { accent_color: "#667788" }
    assert_redirected_to sign_in_path

    post sign_in_path, params: { profile_id: profile.id }
    patch accent_profiles_path, params: { accent_color: "#fff; color: white" }
    follow_redirect!
    assert_select "[role=alert]"
    assert_equal "#aabbcc", profile.reload.accent_color

    patch accent_profiles_path, params: {}
    assert_equal "#aabbcc", profile.reload.accent_color
  end
end
