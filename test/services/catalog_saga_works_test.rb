require "test_helper"

class CatalogSagaWorksTest < ActiveSupport::TestCase
  setup do
    @source = MediaSource.new
    @series = MediaCollection.create!(source_key: @source.key, kind: "series", title: "Original", category: "Anime",
      relative_path: "Anime/Original", search_text: "original", scan_token: "fixture")
    @saga = CatalogSaga.create!(source_key: @source.key, title: "Original", root_path: "Anime/Original")
    @saga.members.create!(media_collection: @series, role: "series", evidence: "series_root")
  end

  test "a movie OVA requires an independent full work with verified identity or explicit inclusion, not a folder alone" do
    ova = movie("Special", "Anime/Original/OAD/Special.mp4")
    member = @saga.members.create!(media_item: ova, role: "ova", evidence: "explicit_ova_folder")
    refute @saga.qualified?
    ova.update!(imdb_id: "tt1000001")
    refute @saga.qualified? # local hint alone is not verified
    ova.create_imdb_title_match!(imdb_id: "tt1000001", media_identity: ova.imdb_identity, rating: 7)
    assert @saga.qualified?
    member.update!(role: "extra")
    refute @saga.qualified?
    member.update!(role: "ova", decision: "excluded")
    refute @saga.qualified?
  end

  test "duplicate identities and ambiguous folder titles are not new independent works without explicit human evidence" do
    saga = CatalogSaga.create!(source_key: @source.key, root_path: "Películas/Sagas/Alias", title: "Alias")
    left = movie("Alias", "Películas/Sagas/Alias/Uno.mp4")
    right = movie("Alias", "Películas/Sagas/Alias/Dos.mp4")
    saga.members.create!(media_item: left, role: "movie", evidence: "same_root_movie")
    member = saga.members.create!(media_item: right, role: "movie", evidence: "same_root_movie")
    refute saga.qualified?
    member.update!(decision: "included", evidence: "manual")
    assert saga.qualified?
    [left, right].each do |item|
      item.create_imdb_title_match!(imdb_id: "tt1000001", media_identity: item.imdb_identity, rating: 7)
    end
    refute saga.qualified?
    right.imdb_title_match.update!(imdb_id: "tt1000002")
    assert saga.qualified?
  end

  test "different unverified filename or NFO IMDb hints do not disambiguate identical titles" do
    saga = CatalogSaga.create!(source_key: @source.key, root_path: "Películas/Sagas/Ambiguous", title: "Ambiguous")
    left = movie("Same title", "Películas/Sagas/Ambiguous/A.mp4")
    right = movie("Same title", "Películas/Sagas/Ambiguous/B.mp4")
    left.update!(imdb_id: "tt2000001", year: 2000)
    right.update!(imdb_id: "tt2000002", year: 2000)
    [left, right].each { |entry| saga.members.create!(media_item: entry, role: "movie", evidence: "same_root_movie") }
    refute saga.qualified?
    left.create_imdb_title_match!(imdb_id: "tt2000001", media_identity: left.imdb_identity, rating: 7)
    refute saga.qualified?
    right.create_imdb_title_match!(imdb_id: "tt2000002", media_identity: right.imdb_identity, rating: 8)
    assert saga.qualified?
  end

  private

  def movie(title, path)
    MediaItem.create!(source_key: @source.key, kind: "movie", category: "Películas", title: title, relative_path: path,
      search_text: MediaText.normalize(title), byte_size: 1, file_modified_at: Time.current, scan_token: "fixture")
  end
end
