require "test_helper"

class SagaSectionIdentityTest < ActionDispatch::IntegrationTest
  setup do
    @source = MediaSource.new
    @series = MediaCollection.create!(source_key: @source.key, kind: "series", title: "Serie de prueba",
      category: "Anime", relative_path: "Anime/Fixture", search_text: "serie de prueba", scan_token: "test",
      imdb_id: "tt2000000")
    @saga = CatalogSaga.create!(source_key: @source.key, title: "Saga prueba", root_path: "Anime/Fixture")
    @saga.members.create!(media_collection: @series, role: "series", evidence: "manual")
    film = MediaItem.create!(source_key: @source.key, kind: "movie", title: "Film independiente", category: "Anime",
      relative_path: "Anime/Fixture/Film.mp4", search_text: "film independiente", byte_size: 1, file_modified_at: Time.current, scan_token: "test")
    @saga.members.create!(media_item: film, role: "movie", evidence: "manual")
    @profile = Profile.create!(name: "Test perfil")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  test "the actual series selector and contextual return identify the same section of every episodic member" do
    regular = member("Regular", role: "episode", season: 2)
    special = member("Especial", role: "episode", season: 0)
    unknown = member("Desconocido", role: "episode")
    unassigned = member("Sin serie", role: "episode", collection: nil)
    ova = member("OAD local", role: "ova", season: 2)
    extra = member("Extra local", role: "extra", season: 2)
    verified = member("Sin temporada local", role: "episode")
    verified.create_imdb_title_match!(imdb_id: "tt2000001", media_identity: verified.imdb_match_identity, rating: 8)
    verified.record_catalog_metadata("imdb", { "match_identity" => verified.imdb_match_identity,
      "parent_imdb_id" => @series.catalog_imdb_id, "season_number" => 3, "episode_number" => 1 }, input_id: "tt2000001")

    origin = browse_path(carpeta: "Anime", orden: "year")
    keys = {
      regular => "series-#{@series.id}-season-2", special => "series-#{@series.id}-season-0",
      unknown => "series-#{@series.id}-season-unknown", unassigned => "series-unassigned-season-unknown",
      ova => "ova", extra => "extra", verified => "series-#{@series.id}-season-3"
    }
    keys.each do |entry, key|
      context = { saga: @saga.id, seccion: key, return_url: origin }
      get catalog_saga_path(@saga, seccion: key, return_url: origin)
      assert_response :success
      assert_select "select[name=seccion], .episode-list", count: 0
      if entry.media_collection_id.nil?
        assert_select ".media-card[href=?]", media_item_path(entry, **context)
      else
        season = SagaEpisodeSections.series_section(key, @series.id)
        get media_collection_path(@series, saga: @saga.id, return_url: origin, temporada: season)
        assert_response :success
        assert_select "select[name=temporada] option[selected][value=?]", season
        assert_select ".episode-list .episode-card[href=?]", media_item_path(entry, **context)
      end
      # A stale section in the URL cannot point Back at a different season.
      get media_item_path(entry, **context.merge(seccion: "series-#{@series.id}-season-99"))
      assert_response :success
      expected = if entry.media_collection_id.nil?
        catalog_saga_path(@saga, return_url: origin, anchor: ActionView::RecordIdentifier.dom_id(entry, "saga-supplementary"))
      else
        media_collection_path(@series, saga: @saga.id, return_url: origin, temporada: season, anchor: "episode-#{entry.id}")
      end
      assert_select ".detail-overview .back-link[href=?]", expected
    end
  end

  test "declared release uses the same profile-visible episodes to resolve a verified section" do
    release = MediaCollection.create!(source_key: @source.key, kind: "series", title: "Verified Archive",
      category: "Anime", relative_path: "Anime/Fixture/OAD", search_text: "archive", scan_token: "test",
      distribution: "oad", distribution_source_url: "https://example.invalid/archive", imdb_id: "tt3000000")
    @saga.members.create!(media_collection: release, role: "series", evidence: "manual")
    visible = member("Visible chapter", role: "ova", collection: release)
    hidden = member("Hidden alternate", role: "ova", collection: release)
    [[visible, 3], [hidden, 4]].each do |entry, season|
      entry.create_imdb_title_match!(imdb_id: "tt3000001", media_identity: entry.imdb_match_identity, rating: 8)
      entry.record_catalog_metadata("imdb", { "match_identity" => entry.imdb_match_identity,
        "parent_imdb_id" => release.catalog_imdb_id, "season_number" => season, "episode_number" => 1 }, input_id: "tt3000001")
    end
    nav = SagaNavigation.for_item(visible, { saga: @saga.id.to_s, seccion: "ova" }, hidden_ids: Set[hidden.id])
    assert_equal "series-#{release.id}-season-3", nav.section
    assert_equal media_collection_path(release, saga: @saga.id, temporada: "3", anchor: "episode-#{visible.id}"), nav.return_path(self)
    same_projection = SeriesEpisodes.new(release, entries: [visible], progress: {}, ratings: ImdbEpisodeRatings.new(release, [visible]), requested: nil)
    assert_equal "3", same_projection.selected
  end

  private

  def member(title, role:, season: nil, collection: @series)
    item = MediaItem.create!(source_key: @source.key, kind: "episode", title: title,
      category: "Anime", media_collection: collection, season: season, episode: (1 if season),
      relative_path: "Anime/Fixture/#{title}.mp4", search_text: MediaText.normalize(title),
      byte_size: 1, file_modified_at: Time.current, scan_token: "test")
    @saga.members.create!(media_item: item, role: role, evidence: "manual")
    item
  end
end
