require "test_helper"
require "tmpdir"

class ManualMetadataTest < ActionDispatch::IntegrationTest
  setup do
    @old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @old_admins = ENV["MELOTRON_ADMIN_PROFILE_IDS"]
    @root = Dir.mktmpdir
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    @admin = Profile.create!(name: "Curator", password: "synthetic-password")
    @viewer = Profile.create!(name: "Viewer")
    ENV["MELOTRON_ADMIN_PROFILE_IDS"] = @admin.id.to_s
    File.binwrite(File.join(@root, "Original (1984).mkv"), "synthetic media")
    File.binwrite(File.join(@root, "Original (1984).nfo"), '<movie><title>Original</title><year>1984</year><plot>Original synopsis</plot><genre>Drama</genre><uniqueid type="imdb">tt1234567</uniqueid><director>Original Director</director></movie>')
    LibraryScan.new(@source).call
    @item = MediaItem.in_source(@source).sole
    post sign_in_path, params: { profile_id: @admin.id, password: "synthetic-password" }
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_source
    ENV["MELOTRON_ADMIN_PROFILE_IDS"] = @old_admins
    FileUtils.rm_rf(ManualArtwork.directory(@item)) if @item
    FileUtils.remove_entry(@root)
  end

  test "ordinary detail is read only and authorized editing is explicit" do
    get media_item_path(@item)
    assert_response :success
    assert_select ".screen-overview .detail-actions a[href=?]", "/titulo/#{@item.id}/editar", count: 0
    assert_select ".screen-overview .detail-actions .button-primary"
    assert_select ".movie-detail #comunidad", count: 1
    assert_select "form[data-manual-metadata]", count: 0
    get "/titulo/#{@item.id}/editar"
    assert_response :success
    assert_select "form[data-manual-metadata] input[name='metadata[title]'][value='Original']"
    assert_select "a[href=?]", media_item_path(@item), text: "Cancelar"
    post sign_in_path, params: { profile_id: @viewer.id }
    get media_item_path(@item)
    assert_select "a[href=?]", "/titulo/#{@item.id}/editar", count: 0
    get "/titulo/#{@item.id}/editar"
    assert_response :forbidden
    patch "/titulo/#{@item.id}/editar", params: { metadata: { title: "Unauthorized" } }
    assert_response :forbidden
    assert_equal "Original", @item.reload.title
  end

  test "manual fields survive refresh and reindex, appear in detail and search, and can be restored individually" do
    original_identity = @item.imdb_match_identity
    original_nfo = @item.nfo_metadata.deep_dup
    @item.create_imdb_title_match!(media_identity: @item.imdb_identity, imdb_id: "tt1234567", rating: 7.2)
    @item.record_catalog_metadata("imdb", { "genres" => ["Drama"], "match_identity" => original_identity }, input_id: "tt1234567")

    update_entry(@item, title: "Edited Faro", year: "2001", synopsis: "Manual synopsis", genres: "Comedy",
      countries: "Argentina", director: "Manual Director | Direction", cast: "Manual Actor")
    assert_redirected_to media_item_path(@item)
    item = @item.reload
    assert_equal "Original", item.title
    assert_equal 1984, item.year
    assert_equal original_identity, item.imdb_match_identity
    assert_equal original_nfo, item.nfo_metadata
    assert_equal "tt1234567", item.official_imdb_match.imdb_id
    assert_equal "Edited Faro", item.display_title
    assert_equal 2001, item.display_year
    assert_equal ["Comedy"], item.catalog_genres
    assert_equal ["Argentina"], item.catalog_countries
    assert_equal [{ "name" => "Manual Director", "role" => "Direction" }], item.catalog_details.dig(:credits, "director")
    assert_equal [{ "name" => "Manual Actor" }], item.catalog_details.dig(:credits, "cast")
    get media_item_path(item)
    assert_select "h1", text: "Edited Faro"
    assert_includes response.body, "Manual synopsis"
    assert_includes response.body, "Manual Director"
    assert_includes response.body, "Argentina"
    assert_equal ["Comedy"], item.reload.catalog_genres
    assert_select ".movie-overview .manual-metadata-source", count: 0
    get catalog_search_path(q: "Edited Faro")
    assert_select "a[href=?] .card-title", media_item_path(item), text: "Edited Faro"
    get browse_path(tipo: "movies", categoria: "Comedia")
    assert_select "a[href=?] .card-title", media_item_path(item), text: "Edited Faro"

    get browse_path(tipo: "movies", anio: "2001", decada: "2000", pais: "Argentina", director: "Manual Director")
    assert_select "#browse-anio option[selected][value='2001']"
    assert_select "#browse-pais option[selected]", text: "Argentina"
    assert_select "a[href=?] .card-title", media_item_path(item), text: "Edited Faro"
    assert_select "#browse-anio option[value='1984']", count: 0
    assert_select "#browse-director option", text: "Original Director", count: 0

    # Same source identity is preserved; changed provider data never replaces a correction.
    LibraryScan.new(@source).call
    @item.reload.record_catalog_metadata("cinemeta", { "genres" => ["Action"], "credits" => { "director" => [{ "name" => "Provider Director" }] }, "imdb_id" => "tt1234567" })
    assert_equal "Edited Faro", @item.reload.display_title
    assert_equal ["Comedy"], @item.catalog_genres
    assert_equal original_identity, @item.imdb_match_identity
    assert_equal "tt1234567", @item.official_imdb_match.imdb_id

    update_entry(@item, reset: %w[title year director genres countries])
    assert_redirected_to media_item_path(@item)
    assert_equal "Original", @item.reload.display_title
    assert_equal 1984, @item.display_year
    assert_includes @item.catalog_genres, "Action"
    assert_includes @item.catalog_details.dig(:credits, "director").map { |person| person["name"] }, "Provider Director"
    assert_empty @item.catalog_countries
    get browse_path(tipo: "movies", anio: "1984", director: "Provider Director")
    assert_select "#browse-anio option[selected][value='1984']"
    assert_select "a[href=?] .card-title", media_item_path(@item), text: "Original"
    assert_select "#browse-pais option", text: "Argentina", count: 0
    assert_equal({ "text" => "Manual synopsis" }, @item.display_synopsis)
    get catalog_search_path(q: "Edited Faro")
    assert_select "a[href=?] .card-title", media_item_path(@item), count: 0
  end

  test "invalid data and stale or tampered edits save nothing" do
    token = edit_token(@item)
    patch edit_item_metadata_path(@item), params: { metadata: { baseline: token, title: "First", year: "invalid" } }
    assert_response :unprocessable_content
    assert_empty @item.reload.manual_metadata
    patch edit_item_metadata_path(@item), params: { metadata: { baseline: token, title: "First" } }
    assert_redirected_to media_item_path(@item)
    patch edit_item_metadata_path(@item), params: { metadata: { baseline: token, title: "Stale" } }
    assert_response :unprocessable_content
    assert_equal "First", @item.reload.display_title
    patch edit_item_metadata_path(@item), params: { metadata: { baseline: "bogus", title: "Tampered" } }
    assert_response :unprocessable_content
    assert_equal "First", @item.reload.display_title
  end

  test "unchanged input does not overwrite an original that refreshed while editing" do
    token = edit_token(@item)
    synopsis = @item.display_synopsis.fetch("text")
    @item.update!(localized_descriptions: {}, description: "Updated source synopsis")
    patch edit_item_metadata_path(@item), params: { metadata: { baseline: token, synopsis: synopsis, title: "New label" } }
    assert_redirected_to media_item_path(@item)
    assert_equal({ "title" => "New label" }, @item.reload.manual_metadata)
    assert_equal "Updated source synopsis", @item.display_synopsis.fetch("text")
  end

  test "a stale edit cannot annotate a different work reindexed at the same path" do
    token = edit_token(@item)
    original_id = @item.id
    File.binwrite(File.join(@root, "Original (1984).nfo"), '<movie><title>Replacement</title><year>2004</year><uniqueid type="imdb">tt2345678</uniqueid></movie>')
    LibraryScan.new(@source).call
    assert_equal original_id, @item.reload.id
    assert_equal "Replacement", @item.title
    patch edit_item_metadata_path(@item), params: { metadata: { baseline: token, title: "Old work's title", director: "Old director" } }
    assert_response :unprocessable_content
    assert_empty @item.reload.manual_metadata
    assert_equal "Replacement", @item.display_title

    update_entry(@item, title: "Verified replacement")
    assert_redirected_to media_item_path(@item)
    assert_equal "Verified replacement", @item.reload.display_title
  end

  test "a replaced file revision invalidates an open edit even if local title and IMDb identity remain unchanged" do
    token = edit_token(@item)
    original_identity = @item.catalog_identity
    File.binwrite(File.join(@root, "Original (1984).mkv"), "replacement synthetic media with different bytes")
    LibraryScan.new(@source).call
    assert_equal original_identity, @item.reload.catalog_identity
    patch edit_item_metadata_path(@item), params: { metadata: { baseline: token, synopsis: "Notes for old file" } }
    assert_response :unprocessable_content
    assert_empty @item.reload.manual_metadata
  end

  test "cover upload is sanitized into app storage and restoring preserves original files" do
    png = File.join(@root, "test-image.png")
    assert system("ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "color=c=red:s=32x48", "-frames:v", "1",
      "-threads", "1", png)
    original = File.binread(png)
    invalid = File.join(@root, "bad.svg")
    File.write(invalid, '<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>')
    update_entry(@item, title: "No thanks", artwork: fixture_file_upload(invalid, "image/png"))
    assert_response :unprocessable_content
    assert_empty @item.reload.manual_metadata
    update_entry(@item, artwork: fixture_file_upload(png, "image/png"))
    assert_redirected_to media_item_path(@item)
    path = ManualArtwork.path(@item.reload)
    assert path
    assert_equal "WEBP", File.binread(path, 12).byteslice(8, 4)
    assert_equal original, File.binread(png)
    assert_equal "synthetic media", File.binread(File.join(@root, @item.relative_path))
    get media_art_path(@item, poster: 1)
    assert_response :success
    assert_equal "image/webp", response.media_type
    assert_equal File.binread(path), response.body
    update_entry(@item, reset: ["artwork"])
    assert_redirected_to media_item_path(@item)
    assert_nil ManualArtwork.path(@item.reload)
    assert_equal original, File.binread(png)
  end

  test "series and albums share edit mode, and collection genre and artist overrides drive navigation" do
    series_dir = File.join(@root, "Series", "Original Series", "Season 1")
    album_dir = File.join(@root, "Música", "Old Artist", "Old Album")
    other_series_dir = File.join(@root, "Series", "Drama Series", "Season 1")
    FileUtils.mkdir_p([series_dir, other_series_dir, album_dir])
    File.binwrite(File.join(series_dir, "S01E01.mkv"), "synthetic video")
    File.write(File.join(series_dir, "S01E01.nfo"), "<episodedetails><genre>Drama</genre></episodedetails>")
    File.binwrite(File.join(other_series_dir, "S01E01.mkv"), "other synthetic video")
    File.write(File.join(other_series_dir, "S01E01.nfo"), "<episodedetails><genre>Drama</genre></episodedetails>")
    File.binwrite(File.join(album_dir, "01 Track.flac"), "synthetic audio")
    File.write(File.join(album_dir, "album.nfo"), "<album><title>Old Album</title><artist>Old Artist</artist><year>1980</year></album>")
    LibraryScan.new(@source).call
    series = MediaCollection.in_source(@source).find_by!(kind: "series", relative_path: "Series/Original Series")
    album = MediaCollection.in_source(@source).find_by!(kind: "album")
    [[series, { title: "Selected Series", genres: "Comedy", cast: "New Actor" }], [album, { title: "Selected Album", year: "1972", artist: "Curated Artist", genres: "Jazz" }]].each do |entry, fields|
      get media_collection_path(entry)
      assert_select ".detail-overview .detail-actions a[href=?]", edit_collection_metadata_path(entry), text: "Editar"
      assert_select ".screen-overview", count: (entry.kind == "series" ? 1 : 0)
      update_entry(entry, **fields)
      assert_redirected_to media_collection_path(entry)
      get media_collection_path(entry)
      assert_select "h1", text: fields.fetch(:title)
    end
    assert_equal "Old Album", album.reload.title
    assert_equal "Old Artist", album.artist
    assert_equal "Curated Artist", album.display_artist
    assert_equal 1972, album.display_year
    get browse_path(tipo: "series", categoria: "Comedia")
    assert_select "a[href=?] .card-title", media_collection_path(series), text: "Selected Series"
    get browse_path(tipo: "series", categoria: "Drama")
    assert_select "a[href=?] .card-title", media_collection_path(series), count: 0
    get music_artist_path(nombre: ArtistCredit.new("Curated Artist").key)
    assert_response :success
    assert_select "a[href=?] .card-title", media_collection_path(album), text: "Selected Album"
    get catalog_search_path(q: "Selected Album")
    assert_select "a[href=?] .card-title", media_collection_path(album), text: "Selected Album"
    LibraryScan.new(@source).call
    assert_equal "Selected Series", series.reload.display_title
    assert_equal "Selected Album", album.reload.display_title
    update_entry(album, reset: ["artist"])
    assert_equal "Old Artist", album.reload.display_artist
  end

  private

  def edit_token(entry)
    get entry.is_a?(MediaCollection) ? edit_collection_metadata_path(entry) : edit_item_metadata_path(entry)
    assert_response :success
    css_select("input[name='metadata[baseline]']").sole["value"]
  end

  def update_entry(entry, **fields)
    token = edit_token(entry)
    path = entry.is_a?(MediaCollection) ? edit_collection_metadata_path(entry) : edit_item_metadata_path(entry)
    patch path, params: { metadata: fields.merge(baseline: token) }
  end
end
