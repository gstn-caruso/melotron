require "test_helper"

class ConcertCatalogIdentityTest < ActiveSupport::TestCase
  test "concert identity distinguishes source and folder and keeps archived recording references" do
    first = recording("Recitales/Artista/En vivo/01 Apertura.mp4", source: "one")
    second = recording("Recitales/Artista/En vivo/02 Cierre.mp4", source: "one")
    similar = recording("Recitales/Otro artista/En vivo/01 Apertura.mp4", source: "one")
    other_source = recording(first.relative_path, source: "two")

    catalog = ConcertCatalog.new(items: MediaItem.where(available: true))
    group = catalog.find(first.id)
    assert_equal [first.id, second.id], group.video_ids
    assert_equal 3, [group, catalog.find(similar.id), catalog.find(other_source.id)].map(&:identity).uniq.size

    first.update!(available: false)
    updated = ConcertCatalog.new(items: MediaItem.where(available: true)).find(group.identity)
    assert_equal group.identity, updated.identity
    assert_equal [second.id], updated.video_ids
    assert_equal [first.id, second.id], updated.known_video_ids

    second.update!(available: false)
    assert_nil ConcertCatalog.new(items: MediaItem.where(available: true)).find(group.identity)
  end

  test "loose multipart recitals preserve group identity and distinguish years" do
    first = recording("Recitales/Artista - En vivo (2009) - DVD1.mp4", year: 2009)
    second = recording("Recitales/Artista - En vivo (2009) - DVD2.mp4", year: 2009)
    later = recording("Recitales/Artista - En vivo (2019) - DVD1.mp4", year: 2019)
    catalog = ConcertCatalog.new(items: MediaItem.where(available: true))
    group = catalog.find(first.id)
    assert_not_equal catalog.find(later.id).identity, group.identity

    first.update!(available: false)
    remaining = ConcertCatalog.new(items: MediaItem.where(available: true)).find(second.id)
    assert_equal group.identity, remaining.identity
    assert_equal [second.id], remaining.video_ids
    assert_equal [first.id, second.id], remaining.known_video_ids
  end

  test "old persisted recommendations can resolve any archived member of a current recital" do
    first = recording("Recitales/Artista/En vivo/01 Apertura.mp4")
    second = recording("Recitales/Artista/En vivo/02 Cierre.mp4")
    first.update!(available: false)
    items = MediaItem.where(source_key: "one", available: true)
    concerts = ConcertCatalog.new(items: items).concerts
    profile = Profile.create!(name: "Ana")
    saved = profile.catalog_recommendations.create!(source_key: "one", generated_at: Time.current,
      selections: { "concerts" => [["concert", first.id]] })

    results = saved.entries_for("concerts", items: items, collections: MediaCollection.none, concerts: concerts)
    assert_equal 1, results.size
    assert_equal second.id, results.first.first_video.id
  end

  private

  def recording(path, source: "one", year: nil)
    MediaItem.create!(source_key: source, relative_path: path, kind: "video", category: "Recitales",
      title: "En vivo", search_text: "en vivo", year: year, byte_size: 100,
      file_modified_at: Time.current, scan_token: "scan")
  end
end
