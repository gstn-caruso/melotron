require "test_helper"
require "tmpdir"

class ConcertKeyAliasesTest < ActionDispatch::IntegrationTest
  setup do
    @old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("concert-aliases")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    @profile = Profile.create!(name: "Curator")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_source
    FileUtils.remove_entry(@root)
  end

  test "verified recital renames preserve old URLs, canonical favorites, recommendations, IDs and NFO" do
    pairs = {
      "Hermética - Monster of Rock - HD - 1080p [-I9ty1cjKE0].mp4" => "Hermética - Monster of Rock.mp4",
      "Almafuerte - Baradero (2016) - HD.mp4" => "Almafuerte - Baradero (2016).mp4",
      "Gustavo Cerati - Ahí Vamos en vivo (2006) - HD.mp4" => "Gustavo Cerati - Ahí Vamos en vivo (2006).mp4",
    }
    pairs.each_key { |old| write(old, "synthetic media") }
    old_nfo = "Gustavo Cerati - Ahí Vamos en vivo (2006) - HD.nfo"
    new_nfo = "Gustavo Cerati - Ahí Vamos en vivo (2006).nfo"
    write(old_nfo, "<movie><title>Gustavo Cerati - Ahí Vamos en Vivo</title><year>2006</year><plot>Synthetic notes</plot><genre>Rock</genre></movie>")
    nfo_text = File.read(path(old_nfo))
    LibraryScan.new(@source).call
    original = catalog
    before = original.concerts
    assert_equal 3, before.size
    before.each do |concert|
      get browse_path(tipo: "concerts", recital: concert.identity)
      assert_response :success
      @profile.concert_favorites.create!(media_item: concert.first_video, concert_key: concert.identity)
    end
    favorite_ids = @profile.concert_favorites.ids.sort
    recommendation = @profile.catalog_recommendations.create!(source_key: @source.key, generated_at: Time.current,
      selections: { "concerts" => before.map { |concert| ["concert", concert.identity] } })
    previous_ids = MediaItem.in_source(@source).ids.sort
    nfo_item = MediaItem.in_source(@source).find_by!(relative_path: "Recitales/#{pairs.keys.last}")
    old_metadata = nfo_item.nfo_metadata.deep_dup
    activity = @profile.media_activities.create!(media_item: nfo_item, position: 30, duration: 100, played_at: Time.current)

    pairs.each do |old, target|
      item = MediaItem.in_source(@source).find_by!(relative_path: "Recitales/#{old}")
      File.rename(path(old), path(target))
      item.update_columns(relative_path: "Recitales/#{target}")
    end
    File.rename(path(old_nfo), path(new_nfo))
    LibraryScan.new(@source).call
    current = catalog
    before.each do |old|
      current_concert = current.find(old.first_video.id)
      assert_not_equal old.identity, current_concert.identity
      assert_equal old.known_video_ids, current_concert.known_video_ids
      ConcertKeyAlias.record_verified_rename!(before: old, after: current_concert, catalog: current)
    end

    assert_equal previous_ids, MediaItem.in_source(@source).ids.sort
    assert_equal old_metadata, nfo_item.reload.nfo_metadata
    assert_equal nfo_text, File.read(path(new_nfo))
    assert_equal 30, activity.reload.position
    assert_equal favorite_ids, @profile.concert_favorites.ids.sort
    assert_equal 3, ConcertKeyAlias.count
    before.each do |old|
      new_concert = current.find(old.first_video.id)
      assert_equal new_concert.identity, catalog.find(old.identity).identity
      assert_equal new_concert.identity, @profile.concert_favorites.find_by!(media_item_id: old.first_video.id).concert_key
      assert_no_changes -> { ConcertKeyAlias.count } do
        get browse_path(tipo: "concerts", recital: old.identity)
        assert_response :success
        assert_select "h1", text: new_concert.title
        get browse_path(tipo: "concerts", recital: new_concert.identity)
        assert_response :success
      end
      post favorite_concert_path(old.identity), params: { favorite: true }, as: :json
      assert_response :success
      assert_equal 3, @profile.concert_favorites.count
    end
    assert_equal before.map { |old| ["concert", catalog.find(old.identity).identity] }, recommendation.reload.selections["concerts"]
  end

  test "rename chains flatten, a key cannot become an active alias or target an unknown group, and sources remain isolated" do
    write("Artist - Event - HD.mp4", "synthetic")
    LibraryScan.new(@source).call
    item = MediaItem.in_source(@source).sole
    first = catalog.find(item.id)
    File.rename(path("Artist - Event - HD.mp4"), path("Artist - Event.mp4"))
    item.update_columns(relative_path: "Recitales/Artist - Event.mp4")
    LibraryScan.new(@source).call
    second_catalog = catalog
    second = second_catalog.find(item.id)
    ConcertKeyAlias.record_verified_rename!(before: first, after: second, catalog: second_catalog)
    assert_equal second.identity, catalog.find(first.identity).identity

    File.rename(path("Artist - Event.mp4"), path("Artist - Live Event.mp4"))
    item.update_columns(relative_path: "Recitales/Artist - Live Event.mp4")
    LibraryScan.new(@source).call
    third_catalog = catalog
    third = third_catalog.find(item.id)
    ConcertKeyAlias.record_verified_rename!(before: second, after: third, catalog: third_catalog)
    assert_equal [third.identity], ConcertKeyAlias.pluck(:canonical_key).uniq
    assert_equal third.identity, catalog.find(first.identity).identity
    assert_equal third.identity, catalog.find(second.identity).identity

    assert_raises(ConcertKeyAlias::InvalidRename) do
      ConcertKeyAlias.record_verified_rename!(before: third, after: first, catalog: third_catalog)
    end
    assert_equal 2, ConcertKeyAlias.count
    other_item = MediaItem.create!(source_key: "other-source", kind: "video", category: "Recitales",
      relative_path: "Recitales/Artist - Live Event.mp4", title: "Artist - Live Event", search_text: "artist",
      byte_size: 1, file_modified_at: Time.current, scan_token: "foreign")
    other = ConcertCatalog.new(items: MediaItem.where(source_key: "other-source", available: true))
    assert other.find(other_item.id)
    assert_nil other.find(first.identity)
    item.update!(available: false)
    assert_nil catalog.find(first.identity)
  end

  test "renaming back into a legacy key or admitting duplicate favorites fails closed" do
    write("Artist - First - HD.mp4", "synthetic")
    write("Artist - Other.mp4", "synthetic")
    LibraryScan.new(@source).call
    item = MediaItem.in_source(@source).find_by!(relative_path: "Recitales/Artist - First - HD.mp4")
    other = MediaItem.in_source(@source).find_by!(relative_path: "Recitales/Artist - Other.mp4")
    original = catalog.find(item.id)
    favorite = @profile.concert_favorites.create!(media_item: item, concert_key: original.identity)
    File.rename(path("Artist - First - HD.mp4"), path("Artist - First.mp4"))
    item.update_columns(relative_path: "Recitales/Artist - First.mp4")
    LibraryScan.new(@source).call
    current_catalog = catalog
    current = current_catalog.find(item.id)
    duplicate = @profile.concert_favorites.create!(media_item: other, concert_key: current.identity)
    assert_raises(ConcertKeyAlias::InvalidRename) do
      ConcertKeyAlias.record_verified_rename!(before: original, after: current, catalog: current_catalog)
    end
    assert_equal original.identity, favorite.reload.concert_key
    assert_equal 0, ConcertKeyAlias.count

    duplicate.destroy!
    ConcertKeyAlias.record_verified_rename!(before: original, after: current, catalog: current_catalog)
    assert_equal current.identity, favorite.reload.concert_key
    File.rename(path("Artist - First.mp4"), path("Artist - First - HD.mp4"))
    item.update_columns(relative_path: "Recitales/Artist - First - HD.mp4")
    LibraryScan.new(@source).call
    returned = catalog
    assert_raises(ConcertKeyAlias::InvalidRename) do
      ConcertKeyAlias.record_verified_rename!(before: current, after: returned.find(item.id), catalog: returned)
    end
    assert_equal 1, ConcertKeyAlias.count
    assert_equal current.identity, favorite.reload.concert_key
  end

  test "a recreated old filename cannot hijack the legacy URL and recommendation remap deduplicates" do
    old_path = "Artist - Original - HD.mp4"
    new_path = "Artist - Original.mp4"
    write(old_path, "original synthetic file")
    LibraryScan.new(@source).call
    original_item = MediaItem.in_source(@source).sole
    original = catalog.find(original_item.id)
    File.rename(path(old_path), path(new_path))
    original_item.update_columns(relative_path: "Recitales/#{new_path}")
    LibraryScan.new(@source).call
    current_catalog = catalog
    current = current_catalog.find(original_item.id)
    rec = @profile.catalog_recommendations.create!(source_key: @source.key, generated_at: Time.current,
      selections: { "concerts" => [["concert", original.identity], ["concert", current.identity], ["concert", original.identity]] })
    ConcertKeyAlias.record_verified_rename!(before: original, after: current, catalog: current_catalog)
    assert_equal [["concert", current.identity]], rec.reload.selections["concerts"]

    write(old_path, "unrelated replacement file")
    LibraryScan.new(@source).call
    replacement = MediaItem.in_source(@source).find_by!(relative_path: "Recitales/#{old_path}")
    assert_not_equal original_item.id, replacement.id
    refreshed = catalog
    replacement_concert = refreshed.find(replacement.id)
    assert_not_equal original.identity, replacement_concert.identity
    assert_not_equal current.identity, replacement_concert.identity
    assert_equal current.identity, refreshed.find(original.identity).identity
    assert_equal [replacement.id], refreshed.find(replacement_concert.identity).known_video_ids

    get browse_path(tipo: "concerts", recital: original.identity)
    assert_response :success
    assert_select "h1", text: current.title
    get browse_path(tipo: "concerts", recital: replacement_concert.identity)
    assert_response :success
    assert_select "h1", text: replacement_concert.title
    post favorite_concert_path(original.identity), params: { favorite: true }, as: :json
    assert_response :success
    post favorite_concert_path(replacement_concert.identity), params: { favorite: true }, as: :json
    assert_response :success
    assert_equal [original_item.id, replacement.id].sort, @profile.concert_favorites.pluck(:media_item_id).sort

    original_item.update!(available: false)
    get browse_path(tipo: "concerts", recital: original.identity)
    assert_response :not_found
    assert_equal replacement_concert.identity, catalog.find(replacement.id).identity
  end

  private

  def path(name)
    File.join(@root, "Recitales", name)
  end

  def write(name, contents)
    FileUtils.mkdir_p(File.dirname(path(name)))
    File.binwrite(path(name), contents)
  end

  def catalog
    ConcertCatalog.new(items: MediaItem.in_source(@source))
  end
end
