require "test_helper"

class ProfileFavoritesTest < ActiveSupport::TestCase
  setup do
    @profile = Profile.create!(name: "Ana")
    @item = MediaItem.create!(source_key: "source", relative_path: "film.mp4",
      kind: "movie", category: "Películas", title: "Film", search_text: "film",
      byte_size: 100, file_modified_at: Time.current, scan_token: "scan")
    @favorites = ProfileFavorites.new(@profile)
    @original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    @playlist = ["favorites", @profile.id, "playlist"]
  end

  teardown do
    Rails.cache = @original_cache
  end

  test "favorite revision is committed together with a toggle" do
    assert_equal true, @favorites.set_item(@item)
    assert_equal 1, @profile.reload.favorites_revision
    assert @profile.media_activities.sole.favorite?

    Rails.cache.write(@playlist, [@item.id])
    Profile.transaction(requires_new: true) do
      assert_equal false, @favorites.set_item(@item)
      assert_equal [@item.id], Rails.cache.read(@playlist)
    end

    assert_nil Rails.cache.read(@playlist)
    assert_equal 2, @profile.reload.favorites_revision
    assert_not @profile.media_activities.sole.favorite?
  end

  test "rollback preserves the old favorite revision and does not evict" do
    @favorites.set_item(@item, favorite: true)
    Rails.cache.write(@playlist, [@item.id])
    Profile.transaction(requires_new: true) do
      @favorites.set_item(@item, favorite: false)
      assert_equal 2, @profile.reload.favorites_revision
      assert_equal [@item.id], Rails.cache.read(@playlist)
      raise ActiveRecord::Rollback
    end

    assert_equal 1, @profile.reload.favorites_revision
    assert @profile.media_activities.sole.favorite?
    assert_equal [@item.id], Rails.cache.read(@playlist)
  end
end
