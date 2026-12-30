require "test_helper"

class SeriesReleaseDetailTest < ActionDispatch::IntegrationTest
  test "a declared OAD has its own chapters, metadata, source and independent comments" do
    source_key = MediaSource.new.key
    parent = MediaCollection.create!(source_key: source_key, kind: "series", category: "Anime",
      relative_path: "Anime/Fixture", title: "Main series", search_text: "fixture", scan_token: "test")
    saga = CatalogSaga.create!(source_key: source_key, root_path: parent.relative_path, title: parent.title)
    saga.members.create!(media_collection: parent, role: "series", evidence: "manual")
    items = (1..2).map do |index|
      item = MediaItem.create!(source_key: source_key, media_collection: parent, kind: "episode", category: "Anime",
        relative_path: "Anime/Fixture/OAD/Archive-0#{index}.mkv", title: "Archive 0#{index}", search_text: "archive",
        scan_token: "test", byte_size: 1, file_modified_at: Time.current)
      saga.members.create!(media_item: item, role: "ova", evidence: "explicit_ova_folder")
      item
    end
    release = SeriesReleaseDeclaration.new(parent: parent, saga: saga, root_path: "Anime/Fixture/OAD",
      item_ids: items.map(&:id), distribution: "oad", title: "Archive release",
      source_url: "https://example.invalid/official", year: 2021, synopsis: "A confirmed synthetic release.").call

    profile = Profile.create!(name: "Synthetic")
    post sign_in_path, params: { profile_id: profile.id }
    get media_collection_path(release)
    assert_response :success
    assert_select ".series-overview h1", text: "Archive release"
    assert_select ".series-overview .detail-meta", text: /OAD.*2021.*2 capítulos/
    assert_select ".series-overview .detail-description", text: "A confirmed synthetic release."
    assert_select ".series-overview a[href='https://example.invalid/official']", text: "Fuente de la edición"
    assert_select 'select[name=temporada] option[selected][value="unknown"]', text: "Capítulos"
    assert_select ".episode-row", count: 2
    playback_path = media_item_path(items.first, reproducir: 1, desde_serie: 1, temporada: "unknown")
    assert_select ".episode-play[href=?]", playback_path
    assert_select ".discussion-composer[action=?]", media_discussion_comments_path(tipo: "serie", id: release.id)
    get playback_path
    assert_response :success
    assert_select ".video-back[href=?]", media_collection_path(release, temporada: "unknown", anchor: "episode-#{items.first.id}")
    get media_collection_path(parent)
    assert_select ".episode-row", count: 0
  end
end
