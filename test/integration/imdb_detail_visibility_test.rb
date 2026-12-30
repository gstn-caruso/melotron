require "test_helper"

class ImdbDetailVisibilityTest < ActionDispatch::IntegrationTest
  setup do
    @source = MediaSource.new
    @profile = Profile.create!(name: "Perfil sintético")
    @series = MediaCollection.create!(source_key: @source.key, kind: "series", title: "Serie sin puntaje",
      category: "Series", relative_path: "Series/Synthetic", search_text: "serie sin puntaje", scan_token: "test")
    @episode = entry("Capítulo sin puntaje", "episode", media_collection: @series, season: 1, episode: 1)
    @movie = entry("Película", "movie")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  test "every detail omits the obsolete IMDb sections even with real scores, preserving the compact badge and community" do
    [@series, @episode, @movie].each do |entry|
      path = entry.is_a?(MediaCollection) ? media_collection_path(entry) : media_item_path(entry)
      get path
      assert_response :success
      assert_select ".screen-score, .episode-imdb-score", count: 0
      assert_no_old_panels
      assert_select "#comunidad .discussion-composer"
    end

    @series.create_imdb_title_match!(imdb_id: "tt2000000", media_identity: @series.imdb_identity, rating: 8.5)
    @episode.create_imdb_title_match!(imdb_id: "tt2000001", media_identity: @episode.imdb_match_identity, rating: 9.0)
    @episode.record_catalog_metadata("imdb", { "match_identity" => @episode.imdb_match_identity, "parent_imdb_id" => "tt2000000",
      "season_number" => 1, "episode_number" => 1 }, input_id: "tt2000001")
    @movie.create_imdb_title_match!(imdb_id: "tt2000002", media_identity: @movie.imdb_match_identity, rating: 7.5)
    { @series => /8[.,]5/, @episode => /9[.,]0/, @movie => /7[.,]5/ }.each do |entry, rating|
      get entry.is_a?(MediaCollection) ? media_collection_path(entry) : media_item_path(entry)
      assert_response :success
      assert_select ".screen-score strong", text: rating
      assert_no_old_panels
      assert_select "#comunidad .discussion-composer"
    end
  end

  private

  def assert_no_old_panels
    assert_select ".imdb-episode-disclosure, .imdb-episode-ratings, .film-links, .imdb-metadata", count: 0
    assert_select "a[href^='https://www.imdb.com/find/']", count: 0
    assert_select ".catalog-footer-imdb"
  end

  def entry(title, kind, **attributes)
    MediaItem.create!({ source_key: @source.key, kind: kind, title: title, category: "Series",
      relative_path: "Series/Synthetic/#{title}.mp4", search_text: title, scan_token: "test",
      byte_size: 1, file_modified_at: Time.current }.merge(attributes))
  end
end
