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

  test "the selector and contextual return identify the same section of every episodic member" do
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
      assert_select "select[name=seccion] option[selected][value=?]", key
      assert_select ".episode-list .episode-card[href=?]", media_item_path(entry, **context)
      # A stale section in the URL cannot point Back at a different season.
      get media_item_path(entry, **context.merge(seccion: "series-#{@series.id}-season-99"))
      assert_response :success
      assert_select ".detail-overview .back-link[href=?]",
        catalog_saga_path(@saga, seccion: key, return_url: origin, anchor: "episode-#{entry.id}")
    end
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
