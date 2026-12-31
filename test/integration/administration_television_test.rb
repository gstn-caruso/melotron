require "test_helper"

class AdministrationTelevisionTest < ActionDispatch::IntegrationTest
  setup do
    @previous_admins = ENV["MELOTRON_ADMIN_PROFILE_IDS"]
    @admin = Profile.create!(name: "TV admin fixture", password: "synthetic-pass")
    @viewer = Profile.create!(name: "TV viewer fixture")
    ENV["MELOTRON_ADMIN_PROFILE_IDS"] = @admin.id.to_s
  end

  teardown { ENV["MELOTRON_ADMIN_PROFILE_IDS"] = @previous_admins }

  test "only authenticated administrators can list and mutate channels" do
    # Keep seeded rows, but isolate the country for the transition from no
    # playable signals to one and back. The fixture transaction restores them.
    TelevisionChannel.where(country: attributes.fetch(:country)).update_all(enabled: false)
    get administration_tv_path
    assert_redirected_to sign_in_path
    post sign_in_path, params: { profile_id: @viewer.id }
    get administration_tv_path
    assert_response :forbidden
    assert_no_difference "TelevisionChannel.count" do
      post administration_tv_path, params: { television_channel: attributes }
      assert_response :forbidden
    end
    post sign_in_path, params: { profile_id: @admin.id, password: "synthetic-pass" }
    get administration_tv_path
    assert_response :success
    assert_select 'select[name="television_channel[country]"] option[value=CV]'
    assert_difference "TelevisionChannel.count", 1 do
      post administration_tv_path, params: { television_channel: attributes }
      assert_redirected_to administration_tv_path
    end
    channel = TelevisionChannel.find_by!(official_url: attributes[:official_url])
    get tv_path(pais: "US")
    assert_select "button[data-tv-embed='abcdefghijk']"
    assert_select "svg a.can-play[href='/tv?pais=US']"
    patch administration_tv_channel_path(channel), params: { television_channel: attributes.merge(name: "Updated fixture", enabled: "0") }
    assert_redirected_to administration_tv_path
    assert_equal "Updated fixture", channel.reload.name
    refute channel.enabled?
    get tv_path(pais: "US")
    assert_select "button[data-tv-embed='abcdefghijk']", count: 0
    assert_select "svg a.can-play[href='/tv?pais=US']", count: 0
    post sign_in_path, params: { profile_id: @viewer.id }
    patch administration_tv_channel_path(channel), params: { television_channel: { enabled: "1" } }
    assert_response :forbidden
    refute channel.reload.enabled?
  end

  test "invalid unauthorized or duplicate playback configuration does not persist" do
    post sign_in_path, params: { profile_id: @admin.id, password: "synthetic-pass" }
    assert_no_difference "TelevisionChannel.count" do
      post administration_tv_path, params: { television_channel: attributes.merge(authorized: "0") }
      assert_response :unprocessable_entity
      post administration_tv_path, params: { television_channel: attributes.merge(youtube_id: "https://invalid.example/embed") }
      assert_response :unprocessable_entity
      post administration_tv_path, params: { television_channel: attributes.merge(youtube_id: "", stream_url: "https://example.com/video.m3u8?token=secret") }
      assert_response :unprocessable_entity
    end
    TelevisionChannel.create!(attributes)
    assert_no_difference "TelevisionChannel.count" do
      post administration_tv_path, params: { television_channel: attributes }
      assert_response :unprocessable_entity
    end
  end

  test "default installation does not reset edited or disabled channels" do
    TelevisionChannel.install_defaults!
    channel = TelevisionChannel.find_by!(youtube_id: "hw4uHyct4vg")
    channel.update!(name: "Edited channel", enabled: false, official_url: "https://example.com/renamed")
    assert_no_difference "TelevisionChannel.count" do
      TelevisionChannel.install_defaults!
    end
    assert_equal "Edited channel", channel.reload.name
    refute channel.enabled?
  end

  test "administration forms enforce CSRF even for an authenticated administrator" do
    post sign_in_path, params: { profile_id: @admin.id, password: "synthetic-pass" }
    previous = AdministrationTelevisionController.allow_forgery_protection
    AdministrationTelevisionController.allow_forgery_protection = true
    get administration_tv_path
    assert_response :success
    assert_select "form input[name=authenticity_token]"
    assert_no_difference "TelevisionChannel.count" do
      post administration_tv_path, params: { television_channel: attributes }
      assert_response :unprocessable_entity
    end
  ensure
    AdministrationTelevisionController.allow_forgery_protection = previous
  end

  test "a code rollback must not drop saved channel configuration" do
    require Rails.root.join("db/migrate/20261229161200_create_television_channels")
    channel = TelevisionChannel.create!(attributes)
    assert_raises(ActiveRecord::IrreversibleMigration) { CreateTelevisionChannels.new.down }
    assert_equal attributes[:name], channel.reload.name
  end

  private

  def attributes
    { country: "US", name: "Synthetic news", official_url: "https://example.com/live", youtube_id: "abcdefghijk", authorized: "1", enabled: "1" }
  end
end
