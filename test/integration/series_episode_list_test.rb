require "test_helper"
require "tmpdir"

class SeriesEpisodeListTest < ActionDispatch::IntegrationTest
  setup do
    @source = MediaSource.new
    @series = MediaCollection.create!(source_key: @source.key, kind: "series", title: "Serie de prueba",
      category: "Anime", relative_path: "Anime/Test", search_text: "serie de prueba", scan_token: "test")
    @profile = Profile.create!(name: "Ana")
    @other = Profile.create!(name: "Luz")
    @first = episode("Episodio 1", 1, 1)
    @second = episode("Un viaje distinto", 1, 2, description: "Una historia inventada para probar el diseño.")
    @later = episode("Episode 1", 2, 1)
    @extra = episode("Material adicional", 1, 1, folder: "Extras")
    @unknown = episode("Sin número", nil, nil)
    @other.media_activities.create!(media_item: @later, position: 50, duration: 120, played_at: Time.current)
    post sign_in_path, params: { profile_id: @profile.id }
  end

  test "one selected season uses real titles, cached duration, profile progress and separate extras" do
    @second.create_file_metadata!(byte_size: @second.byte_size, file_modified_at: @second.file_modified_at,
      data: { "format" => { "duration" => "1440.0" } })
    get media_collection_path(@series)
    assert_response :success
    assert_select ".series-detail .catalog-work-background.series-intro", count: 1
    assert_select ".series-overview h1", text: "Serie de prueba"
    assert_select ".series-overview .detail-poster", count: 1
    assert_select ".series-overview .back-link[hidden][data-remote-back-fallback][href=?]", browse_path(tipo: "series")
    assert_select ".series-primary-actions > a[href=?]", media_item_path(@first, reproducir: 1, desde_serie: 1, temporada: "1"), text: /Reproducir/
    assert_select ".series-detail #comunidad .discussion-composer", count: 1
    assert_select ".episode-row .episode-play[href=?]", media_item_path(@first, reproducir: 1, desde_serie: 1, temporada: "1"), count: 1
    assert_select ".episode-row .episode-play[href=?]", media_item_path(@second, reproducir: 1, desde_serie: 1, temporada: "1"), count: 1
    assert_select 'select[name=temporada][aria-controls=series-episode-results] option[selected][value="1"]'
    assert_select 'ol#series-episode-results.episode-list', count: 1
    assert_select ".season-episode-list .episode-card", count: 2
    assert_select ".episode-row > .episode-card > svg", count: 0
    assert_select ".episode-row > .favorite-form > button.favorite-button[aria-pressed]", count: 2
    assert_select ".season-episode-list .episode-card[href=?]", media_item_path(@later), count: 0
    assert_select ".episode-card[href=?] .episode-title", media_item_path(@first), text: "Episodio 1"
    assert_select ".episode-card[href=?] .episode-title", media_item_path(@second), text: "2. Un viaje distinto"
    assert_select ".episode-card[href=?] .episode-duration", media_item_path(@second), text: /24/
    assert_select ".episode-card[href=?] .episode-description", media_item_path(@second), text: /historia inventada/
    assert_select ".episode-extras", count: 0
    assert_select 'select[name=temporada] option[value="extra"]'
    get media_collection_path(@series, temporada: "extra")
    assert_select 'select[name=temporada] option[selected][value="extra"]'
    assert_select ".episode-list", count: 1
    assert_select ".episode-card[href=?]", media_item_path(@extra, temporada: "extra")
    assert_select ".episode-row .episode-play[href=?]", media_item_path(@extra, reproducir: 1, desde_serie: 1, temporada: "extra")
    assert_select ".series-primary-actions > a[href=?]", media_item_path(@extra, reproducir: 1, desde_serie: 1, temporada: "extra")
    assert_select ".episode-card[href=?]", media_item_path(@first), count: 0
    get media_collection_path(@series, temporada: 1)
    assert_select ".episode-card img", count: 0
    assert_select ".imdb-episode-disclosure", count: 0
    assert_select ".imdb-episode-ratings", count: 0

    @profile.media_activities.create!(media_item: @later, position: 30, duration: 100, played_at: Time.current)
    get media_collection_path(@series)
    assert_select 'select[name=temporada] option[selected][value="2"]'
    assert_select ".season-episode-list .episode-card", count: 1
    assert_select ".episode-card[href=?] progress[value='30']", media_item_path(@later)
    assert_select ".detail-actions a[href=?]", media_item_path(@later, reproducir: 1, desde_serie: 1, temporada: "2"), text: /Continuar/
    get media_collection_path(@series, temporada: 1)
    assert_select 'select[name=temporada] option[selected][value="1"]'
    assert_select ".season-episode-list .episode-card", count: 2
    get media_collection_path(@series, temporada: "unknown")
    assert_select ".season-episode-list .episode-card[href=?]", media_item_path(@unknown)
    get media_collection_path(@series, temporada: "not-valid")
    assert_select 'select[name=temporada] option[selected][value="2"]'
  end

  test "the next available season continues real viewing, but an already watched title is replayable" do
    [@first, @second].each do |entry|
      @profile.media_activities.create!(media_item: entry, manual_watched: true)
    end
    get media_collection_path(@series)
    assert_select ".series-primary-actions > a[href=?]", media_item_path(@later, reproducir: 1, desde_serie: 1, temporada: "2"), text: /Continuar reproducción/
    @profile.media_activities.create!(media_item: @later, manual_watched: true)
    get media_collection_path(@series, temporada: 2)
    assert_select ".series-primary-actions > a[href=?]", media_item_path(@later, reproducir: 1, desde_serie: 1, temporada: "2"), text: /Reproducir/
  end

  test "standalone episode list playback returns to the actual season or extra row, including after the next episode" do
    ova = episode("OAD 01", nil, nil)
    { @first => "1", @later => "2", @extra => "extra", ova => "ova" }.each do |entry, section|
      get media_collection_path(@series, temporada: section)
      path = media_item_path(entry, reproducir: 1, desde_serie: 1, temporada: section)
      assert_select ".episode-row .episode-play[href=?]", path, count: 1
      get path
      assert_response :success
      assert_select ".video-back[href=?][data-remote-return-exact]",
        media_collection_path(@series, temporada: section, anchor: "episode-#{entry.id}"), text: "Volver"
    end

    # A caller cannot spoof another season or another return URL.
    get media_item_path(@later, reproducir: 1, desde_serie: 1, temporada: "1", return_url: "https://other.invalid")
    assert_select ".video-back[href=?]", media_collection_path(@series, temporada: "2", anchor: "episode-#{@later.id}")
    get media_item_path(@first, reproducir: 1, desde_serie: 1, temporada: "1")
    assert_select ".video-tools a[href=?]", media_item_path(@second, reproducir: 1, desde_serie: 1)
    get media_item_path(@second, reproducir: 1, desde_serie: 1)
    assert_select ".video-back[href=?]", media_collection_path(@series, temporada: "1", anchor: "episode-#{@second.id}")

    # Playback entered from the standalone episode detail remains an episode
    # detail return, with its original validated section retained.
    get media_item_path(ova, temporada: "ova")
    path = media_item_path(ova, reproducir: 1, temporada: "ova")
    assert_select ".detail-actions a[href=?]", path
    get path
    assert_select ".video-back[href=?]", media_item_path(ova, temporada: "ova")
    get media_item_path(ova, temporada: "ova")
    assert_select ".detail-overview .back-link[href=?]", media_collection_path(@series, temporada: "ova", anchor: "series-episodes")
  end

  test "alternate unnumbered local variants return to their actual projected section" do
    alternate = episode("Variante", nil, nil)
    @series.create_imdb_title_match!(imdb_id: "tt2000000", media_identity: @series.imdb_identity, rating: 8)
    [@unknown, alternate].each do |item|
      item.create_imdb_title_match!(imdb_id: "tt2000001", media_identity: item.imdb_match_identity, rating: 9)
      item.record_catalog_metadata("imdb", { "match_identity" => item.imdb_match_identity,
        "parent_imdb_id" => "tt2000000", "season_number" => 3, "episode_number" => 1 }, input_id: "tt2000001")
    end
    get media_collection_path(@series, temporada: "unknown")
    row = css_select(".episode-row .episode-play").sole
    path = row["href"]
    target = [@unknown, alternate].find { |item| path.start_with?(media_item_path(item) + "?") }
    assert target
    get path
    assert_select ".video-back[href=?]", media_collection_path(@series, temporada: "unknown", anchor: "episode-#{target.id}")
  end

  test "a generic local title uses confirmed IMDb title and runtime only for its verified episode" do
    @series.create_imdb_title_match!(imdb_id: "tt2000000", media_identity: @series.imdb_identity, rating: 8)
    [@first, @later].each_with_index do |entry, index|
      imdb_id = "tt200000#{index + 1}"
      entry.create_imdb_title_match!(imdb_id: imdb_id, media_identity: entry.imdb_match_identity, rating: 9)
      entry.record_catalog_metadata("imdb", { "match_identity" => entry.imdb_match_identity,
        "primary_title" => "Una historia #{index + 1}", "runtime_minutes" => 24, "parent_imdb_id" => (index.zero? ? "tt2000000" : "tt9999999"),
        "season_number" => entry.season, "episode_number" => entry.episode }, input_id: imdb_id)
    end
    get media_collection_path(@series, temporada: 1)
    assert_select ".episode-card[href=?] .episode-title", media_item_path(@first), text: "1. Una historia 1"
    assert_select ".episode-card[href=?] .episode-duration", media_item_path(@first), text: /24/
    get media_collection_path(@series, temporada: 2)
    assert_select ".episode-card[href=?] .episode-title", media_item_path(@later), text: "Episodio 1"
    assert_select ".episode-card[href=?] .episode-duration", media_item_path(@later), count: 0
  end

  test "only explicit unnumbered ancillary names are separate from regular seasons" do
    opening = episode("Opening 1", nil, nil)
    ending = episode("Ending II", nil, nil)
    oad = episode("OAD 01", nil, nil)
    regular = episode("Opening the door", 1, 3)
    get media_collection_path(@series, temporada: 1)
    assert_select ".episode-list", count: 1
    assert_select ".episode-card[href=?]", media_item_path(regular)
    assert_select ".episode-card[href=?]", media_item_path(opening, temporada: "extra"), count: 0
    assert_select ".episode-card[href=?]", media_item_path(oad, temporada: "ova"), count: 0
    assert_select 'select[name=temporada] option[value="extra"]', text: "Extras"
    assert_select 'select[name=temporada] option[value="ova"]', text: "OVA / OAD"

    get media_collection_path(@series, temporada: "extra")
    assert_select ".episode-list", count: 1
    assert_select ".episode-card", count: 3
    assert_select ".episode-card[href=?]", media_item_path(opening, temporada: "extra")
    assert_select ".episode-card[href=?]", media_item_path(ending, temporada: "extra")
    assert_select ".episode-card[href=?]", media_item_path(oad, temporada: "ova"), count: 0
    assert_select ".episode-card[href=?]", media_item_path(regular), count: 0
    get media_collection_path(@series, temporada: "ova")
    assert_select ".episode-list", count: 1
    assert_select ".episode-card", count: 1
    assert_select ".episode-card[href=?]", media_item_path(oad, temporada: "ova")
    assert_select 'select[name=temporada] option[selected][value="ova"]'
    get media_item_path(oad, temporada: "ova")
    assert_select ".detail-overview a[href=?]", media_collection_path(@series, temporada: "ova", anchor: "series-episodes")
    get media_collection_path(@series, temporada: "unknown")
    assert_select ".season-episode-list .episode-card", count: 1
  end

  test "season zero is a selectable special and a series with only ancillary sections still has a selector" do
    special = episode("Especial", 0, 1)
    get media_collection_path(@series)
    assert_select 'select[name=temporada] option[value="0"]', text: "Especiales"
    assert_select ".episode-card[href=?]", media_item_path(special), count: 0
    get media_collection_path(@series, temporada: 0)
    assert_select ".episode-card[href=?]", media_item_path(special)
    assert_select ".episode-list", count: 1
    [@first, @second, @later, @unknown, special].each { |entry| entry.update!(available: false) }
    get media_collection_path(@series)
    assert_select 'select[name=temporada] option[selected][value="extra"]'
    assert_select ".episode-list", count: 1
    assert_select ".episode-card[href=?]", media_item_path(@extra, temporada: "extra")
  end

  test "extra detail uses the shared overview, cached frame and compact watch control without IMDb lookup" do
    file = MediaFiles.new(@extra).send(:artifact_path, MediaFiles::EXTRA_FRAME_CACHE)
    FileUtils.mkdir_p(file.dirname)
    File.binwrite(file, "RIFF\x00\x00\x00\x00WEBP".b)
    get media_item_path(@extra, temporada: "extra")
    assert_response :success
    assert_select ".extra-overview .detail-cover img[src=?]", media_art_path(@extra, extra_thumbnail: 1)
    assert_select ".extra-intro.catalog-work-background .extra-overview h1", text: "Material adicional"
    get media_item_path(@extra)
    assert_select ".extra-overview h1", text: "Material adicional"
    assert_select ".extra-overview .watch-status #watch-status-heading", count: 1
    assert_select ".extra-overview .watch-status [data-watch-toggle][aria-pressed=false]", text: /Marcar como visto/
    assert_select ".extra-primary-actions .favorite-button"
    assert_select ".extra-detail .discussion-composer"
    assert_select ".extra-detail .screen-file-details, .extra-detail .film-links", count: 0
    patch media_watch_activity_path(@extra, temporada: "extra"), params: { operation: "watched" }
    assert_redirected_to media_item_path(@extra, temporada: "extra", anchor: "watch-status")
    follow_redirect!
    assert_select ".extra-overview .watch-status [data-watch-toggle][aria-pressed=true]", text: /Marcar como no visto/
    assert_not @other.media_activities.exists?(media_item: @extra)
    get media_item_path(@first)
    assert_select ".extra-overview", count: 0
  ensure
    FileUtils.rm_f(file) if file
  end

  test "standalone saga extra and generic videos support watched; only extra supports comments" do
    video = episode("Entrevista", nil, nil, folder: "Extras", kind: "video", media_collection: nil)
    generic = episode("Video general", nil, nil, kind: "video", media_collection: nil)
    film = episode("Película", nil, nil, kind: "movie", media_collection: nil)
    saga = CatalogSaga.create!(source_key: @source.key, title: "Saga de prueba", root_path: "Anime/Test")
    saga.members.create!(media_collection: @series, role: "series", evidence: "manual")
    saga.members.create!(media_item: film, role: "movie", evidence: "manual")
    saga.members.create!(media_item: video, role: "extra", evidence: "manual")

    [media_item_path(video), media_item_path(video, saga: saga.id)].each do |path|
      get path
      assert_response :success
      assert_select ".extra-overview h1", text: "Entrevista"
      assert_select ".extra-overview .watch-status [data-watch-toggle]"
      assert_select ".extra-detail .discussion-composer"
    end
    patch media_watch_activity_path(video, saga: saga.id), params: { operation: "watched" }
    assert_response :see_other
    activity = @profile.media_activities.find_by!(media_item: video)
    assert activity.watched?
    assert_equal 1, activity.progress_revision
    assert_equal :ignored, MediaActivity.record_progress(profile: @profile, media_item: video,
      position: 30, duration: 120, completed: false, revision: 0).status
    assert activity.reload.watched?
    post media_discussion_comments_path(tipo: "titulo", id: video.id), params: { feedback: { body: "Comentario de prueba", rating: "4" } }
    assert_response :see_other
    assert_equal 1, video.media_comments.where(profile: @profile).count
    assert_equal 4, video.media_ratings.find_by!(profile: @profile).rating
    refute @other.media_activities.exists?(media_item: video)

    get media_item_path(generic)
    assert_select ".extra-overview, .discussion-composer", count: 0
    patch media_watch_activity_path(generic), params: { operation: "watched" }
    assert_response :see_other
    post media_discussion_comments_path(tipo: "titulo", id: generic.id), params: { feedback: { body: "No permitido" } }
    assert_response :not_found
    assert @profile.media_activities.find_by!(media_item: generic).watched?
  end

  test "extra and episode preferences share real controls and hidden chapters are excluded from own playback" do
    get media_item_path(@extra, temporada: "extra")
    assert_select ".screen-primary-actions .favorite-button"
    assert_select ".screen-primary-actions form.movie-preference-form", count: 3
    patch movie_preference_path(@extra, temporada: "extra"), params: { operation: "like", profile_id: @profile.id }
    assert_redirected_to media_item_path(@extra, temporada: "extra")
    assert_equal "liked", @profile.media_activities.find_by!(media_item: @extra).movie_reaction
    patch movie_preference_path(@extra, temporada: "extra"), params: { operation: "hide", profile_id: @profile.id }
    assert_redirected_to media_collection_path(@series, temporada: "extra")
    assert @profile.media_activities.find_by!(media_item: @extra).movie_hidden?
    patch movie_preference_path(@second), params: { operation: "hide", profile_id: @profile.id }
    get media_collection_path(@series, temporada: 1)
    assert_select ".episode-card[href=?]", media_item_path(@second), count: 0
    get media_item_path(@first, reproducir: 1, desde_serie: 1, temporada: 1)
    assert_select ".video-tools a[href=?]", media_item_path(@second, reproducir: 1, desde_serie: 1), count: 0
    get hidden_movies_profiles_path
    assert_select "form[action=?]", movie_preference_path(@second)
    second = open_session
    second.post sign_in_path, params: { profile_id: @other.id }
    second.get media_collection_path(@series, temporada: 1)
    second.assert_select ".episode-card[href=?]", media_item_path(@second)
    patch movie_preference_path(@second), params: { operation: "restore", profile_id: @profile.id, from: "profile" }
    get media_collection_path(@series, temporada: 1)
    assert_select ".episode-card[href=?]", media_item_path(@second)
  end

  test "cached thumbnail is local and missing thumbnails never probe the original" do
    file = MediaFiles.new(@first).send(:artifact_path, "art.webp")
    FileUtils.mkdir_p(file.dirname)
    File.binwrite(file, "RIFF\x00\x00\x00\x00WEBP".b)
    get media_collection_path(@series)
    assert_select ".episode-card img[src=?]", media_art_path(@first, thumbnail: 1)
    assert_select ".episode-card[href=?] img", media_item_path(@second), count: 0
    get media_art_path(@first, thumbnail: 1)
    assert_response :success
    assert_equal "image/webp", response.media_type
    get media_art_path(@second, thumbnail: 1)
    assert_response :not_found
  ensure
    FileUtils.rm_f(file) if file
  end

  test "already numbered filenames and NFO titles keep their prefix exactly once" do
    previous = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("numbered-episodes") do |root|
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      folder = File.join(root, "Anime/Prueba/Temporada 1")
      FileUtils.mkdir_p(folder)
      File.binwrite(File.join(folder, "S01E01 - 01 - Journey.mp4"), "synthetic")
      File.binwrite(File.join(folder, "S01E02.mp4"), "synthetic")
      File.write(File.join(folder, "S01E02.nfo"), "<episodedetails><title>Episode 2 - Return</title></episodedetails>")
      File.binwrite(File.join(folder, "S01E03.mp4"), "synthetic")
      File.write(File.join(folder, "S01E03.nfo"), "<episodedetails><title>19 - Days</title></episodedetails>")
      source = MediaSource.new
      assert_equal 3, LibraryScan.new(source).call
      series = MediaCollection.in_source(source).sole
      get media_collection_path(series)
      assert_response :success
      assert_equal ["01 - Journey", "Episode 2 - Return", "3. 19 - Days"], css_select(".episode-title").map(&:text)
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = previous
  end

  private

  def episode(title, season, number, folder: nil, **attributes)
    path = ["Anime/Test", folder || "Temporada #{season || 'sin número'}", "#{title}.mkv"].join("/")
    MediaItem.create!({ source_key: @source.key, kind: "episode", category: "Anime", title: title,
      media_collection: @series, relative_path: path, season: season, episode: number,
      search_text: MediaText.normalize(title), byte_size: 12, file_modified_at: Time.current,
      scan_token: "test" }.merge(attributes))
  end
end
