require "test_helper"
require "tmpdir"

class PersonalCollectionsTest < ActionDispatch::IntegrationTest
  setup do
    @previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("personal-collections-test")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    @ana = Profile.create!(name: "Ana")
    @leo = Profile.create!(name: "Leo")
    @film = item("Faro")
    @series = collection("Órbita", "series")
    @album = collection("Bruma", "album")
    post sign_in_path, params: { profile_id: @ana.id }
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @previous_source
    FileUtils.remove_entry(@root)
  end

  test "create, add mixed titles from details, rename, reorder, remove and delete independently of favorites" do
    get catalog_home_path
    assert_select ".catalog-footer a[href=?]", personal_collections_path
    assert_select ".page-home .personal-collections", count: 0

    post personal_collections_path, params: { personal_collection: { name: "Noches" } }
    list = @ana.personal_collections.sole
    assert_redirected_to personal_collection_path(list)
    get media_item_path(@film)
    assert_response :success
    assert_select "form[action=?] button[name=personal_collection_id][value=?]", add_personal_collection_entry_path, list.id.to_s
    get media_collection_path(@series)
    assert_select "form[action=?]", add_personal_collection_entry_path
    get media_collection_path(@album)
    assert_select "form[action=?]", add_personal_collection_entry_path

    add(list, "item", @film)
    add(list, "collection", @series)
    add(list, "collection", @album)
    add(list, "item", @film)
    assert_equal 3, list.entries.count
    @ana.media_activities.create!(media_item: @film, favorite: true, position: 10)
    patch personal_collection_path(list), params: { personal_collection: { name: "Elegidas" } }
    assert_equal "Elegidas", list.reload.name

    last = list.entries.find_by!(media_collection: @album)
    patch personal_collection_entry_path(list, last), params: { direction: "up" }
    assert_redirected_to personal_collection_path(list, anchor: "personal_collection_media_collection_#{@album.id}")
    get personal_collection_path(list)
    assert_response :success
    assert_equal ["Faro", "Bruma", "Órbita"], css_select(".personal-collection-grid .card-title").map(&:text)
    assert_select ".personal-collection-grid .media-card[href=?]", media_collection_path(@album)

    delete personal_collection_entry_path(list, last)
    assert_equal 2, list.entries.count
    post sign_out_path
    post sign_in_path, params: { profile_id: @ana.id }
    get personal_collection_path(list)
    assert_select "h1", text: "Elegidas"
    assert_select ".personal-collection-grid .card-title", count: 2

    delete personal_collection_path(list)
    assert_not PersonalCollection.exists?(list.id)
    assert MediaItem.exists?(@film.id)
    assert MediaCollection.exists?(@series.id)
    assert MediaCollection.exists?(@album.id)
    assert @ana.media_activities.find_by!(media_item: @film).favorite?
    assert_equal 10, @ana.media_activities.find_by!(media_item: @film).position
  end

  test "lists and membership writes are scoped to the current profile and active catalog source" do
    list = @ana.personal_collections.create!(name: "Privada")
    add(list, "item", @film)
    membership = list.entries.sole
    outside = item("Otra", source_key: "other")
    unavailable = item("Oculta", available: false)

    assert_no_difference "PersonalCollectionEntry.count" do
      add(list, "item", outside)
      assert_response :not_found
      add(list, "item", unavailable)
      assert_response :not_found
    end

    post sign_out_path
    post sign_in_path, params: { profile_id: @leo.id }
    get personal_collections_path
    assert_select ".personal-collection-list a", text: "Privada", count: 0
    get personal_collection_path(list)
    assert_response :not_found
    patch personal_collection_path(list), params: { personal_collection: { name: "Changed" } }
    assert_response :not_found
    add(list, "item", @film)
    assert_response :not_found
    patch personal_collection_entry_path(list, membership), params: { direction: "down" }
    assert_response :not_found
    delete personal_collection_entry_path(list, membership)
    assert_response :not_found
    delete personal_collection_path(list)
    assert_response :not_found
    assert_equal "Privada", list.reload.name
    assert_equal 1, list.entries.count
    get media_item_path(@film)
    assert_select ".personal-collection-add button", count: 0
  end

  test "previously saved unavailable titles are hidden without losing their membership" do
    list = @ana.personal_collections.create!(name: "Conservadas")
    add(list, "item", @film)
    @film.update!(available: false)
    get personal_collection_path(list)
    assert_response :success
    assert_select ".personal-collection-grid .card-title", count: 0
    assert_equal 1, list.entries.count
    @film.update!(available: true)
    get personal_collection_path(list)
    assert_select ".personal-collection-grid .card-title", text: "Faro"
  end

  test "manual title overrides and music playlists stay independent of collection membership" do
    @film.update!(manual_metadata: { "title" => "Faro curado" })
    track = item("Canción", kind: "track")
    playlist = @ana.music_playlists.create!(title: "Escuchar", source_key: @source.key)
    playlist.append_tracks([track])
    list = @ana.personal_collections.create!(name: "Mezcla")
    add(list, "item", @film)
    add(list, "item", track)

    get personal_collection_path(list)
    assert_response :success
    assert_select ".card-title", text: "Faro curado"
    assert_select ".personal-collection-controls[aria-label=?]", "Gestionar Faro curado"
    assert_select ".personal-collection-controls[aria-label=?]", "Gestionar Faro", count: 0
    delete personal_collection_path(list)
    assert_equal [track.id], playlist.reload.entries.pluck(:media_item_id)
    assert_equal "Faro curado", @film.reload.display_title
    assert MediaItem.exists?(track.id)
  end

  private

  def item(title, **attributes)
    path = "#{title}.mp4"
    File.binwrite(File.join(@root, path), "video")
    MediaItem.create!({ kind: "movie", source_key: @source.key, relative_path: path, category: "Cine",
      title: title, search_text: title, scan_token: "test", byte_size: 5, file_modified_at: Time.current }.merge(attributes))
  end

  def collection(title, kind)
    MediaCollection.create!(kind: kind, source_key: @source.key, relative_path: title, category: kind,
      title: title, search_text: title, scan_token: "test")
  end

  def add(list, type, entry)
    post add_personal_collection_entry_path, params: { personal_collection_id: list.id, entry_type: type, entry_id: entry.id }
  end
end
