require "test_helper"
require "tmpdir"

class RetiredPersonalCollectionsTest < ActionDispatch::IntegrationTest
  # The old storage schema remains available for rollback, but no domain
  # models or routes expose it. These test-only table wrappers seed legacy rows.
  LegacyCollection = Class.new(ApplicationRecord) { self.table_name = "personal_collections" }
  LegacyEntry = Class.new(ApplicationRecord) { self.table_name = "personal_collection_entries" }

  setup do
    @previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("retired-collections")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    @profile = Profile.create!(name: "Synthetic")
    @film = item("Faro")
    @series = collection("Órbita", "series")
    @album = collection("Bruma", "album")
    @track = item("Canción", kind: "track", media_collection: @album)
    @list = LegacyCollection.create!(profile_id: @profile.id, name: "Legacy fixture")
    @membership = LegacyEntry.create!(personal_collection_id: @list.id, media_item_id: @film.id, position: 1)
    @playlist = @profile.music_playlists.create!(title: "Música", source_key: @source.key)
    @playlist.append_tracks([@track])
    @profile.media_activities.create!(media_item: @film, favorite: true, position: 10)
    post sign_in_path, params: { profile_id: @profile.id }
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @previous_source
    FileUtils.remove_entry(@root)
  end

  test "no retired collection link on home or selectors on movie series album; music playlist and favorites stay" do
    get catalog_home_path
    assert_response :success
    assert_select ".catalog-footer a[href='/colecciones-personales']", count: 0
    [media_item_path(@film), media_collection_path(@series), media_collection_path(@album), media_item_path(@track)].each do |path|
      get path
      assert_response :success
      assert_select ".personal-collection-picker", count: 0
      assert_select "form[action='/colecciones-personales/agregar']", count: 0
      assert_select "a[href='/colecciones-personales']", count: 0
    end
    get music_playlist_path(@playlist)
    assert_response :success
    assert_equal [@track.id], @playlist.entries.pluck(:media_item_id)
    get favorites_path
    assert_response :success
    assert @profile.media_activities.find_by!(media_item: @film).favorite?
    assert_equal 10, @profile.media_activities.find_by!(media_item: @film).position
    assert LegacyCollection.exists?(@list.id)
    assert LegacyEntry.exists?(@membership.id)
  end

  test "all old collection read and mutation routes are unrecognized; latent records are unchanged" do
    routes = Rails.application.routes
    base = "/colecciones-personales"
    %w[get post].each { |method| assert_raises(ActionController::RoutingError) { routes.recognize_path(base, method: method) } }
    %w[get patch put delete].each do |method|
      assert_raises(ActionController::RoutingError) { routes.recognize_path("#{base}/#{@list.id}", method: method) }
    end
    assert_raises(ActionController::RoutingError) { routes.recognize_path("#{base}/agregar", method: :post) }
    %w[patch put delete].each do |method|
      assert_raises(ActionController::RoutingError) { routes.recognize_path("#{base}/#{@list.id}/entradas/#{@membership.id}", method: method) }
    end
    assert_equal "Legacy fixture", @list.reload.name
    assert_equal @film.id, @membership.reload.media_item_id
  end

  private

  def item(title, **attributes)
    path = "#{title}.mp4"
    File.binwrite(File.join(@root, path), "media")
    MediaItem.create!({ kind: "movie", source_key: @source.key, relative_path: path, category: "Cine",
      title: title, search_text: title, scan_token: "test", byte_size: 5, file_modified_at: Time.current }.merge(attributes))
  end

  def collection(title, kind)
    MediaCollection.create!(kind: kind, source_key: @source.key, relative_path: title, category: kind,
      title: title, search_text: title, scan_token: "test")
  end
end
