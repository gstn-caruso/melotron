require "test_helper"
require "tmpdir"

class ArtistCreditLookupTest < ActionDispatch::IntegrationTest
  test "a large library resolves a full Unicode artist credit without reading unrelated artist names" do
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir do |root|
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      source = MediaSource.new
      add_file(root, "Music/A/First (2000)/01 Tema.flac")
      add_file(root, "Music/A/First (2000)/album.nfo", "<album><artist>Árbol / Straße</artist></album>")
      add_file(root, "Music/B/Second (2010)/01 Tema.flac")
      add_file(root, "Music/B/Second (2010)/album.nfo", "<album><artist>A\u0301RBOL  /  STRASSE</artist></album>")
      add_file(root, "Music/Suelta.mp3")
      add_file(root, "Music/Suelta.nfo", "<song><artist>Árbol / Straße</artist></song>")
      add_file(root, "Music/C/Otro album/01 Tema.flac")
      add_file(root, "Music/C/Otro album/album.nfo", "<album><artist>Arbol / Strasse</artist></album>")
      add_file(root, "Music/D/Colaboración/01 Tema.flac")
      add_file(root, "Music/D/Colaboración/album.nfo", "<album><artist>Árbol</artist></album>")
      180.times do |index|
        add_file(root, "Music/Otro #{index}/Disco/01 Tema.flac")
        add_file(root, "Music/Suelta #{index}.mp3")
        add_file(root, "Music/Suelta #{index}.nfo", "<song><artist>Otro #{index}</artist></song>")
      end
      LibraryScan.new(source).call
      post sign_in_path, params: { profile_id: Profile.create!(name: "Julia").id }

      queries = []
      subscriber = ->(_name, _started, _finished, _id, payload) { queries << payload[:sql] }
      ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
        get music_artist_path(nombre: "  A\u0301RBOL  /  strasse  ")
      end
      assert_response :success
      assert_equal %w[First Second], css_select(".artist-discography .media-album .card-title").map(&:text)
      assert_select ".media-track .card-title", text: "Suelta", count: 1
      assert_empty queries.grep(/SELECT .*"media_(?:items|collections)"\."id", "media_(?:items|collections)"\."artist" FROM/)
      assert queries.any? { |sql| sql.match?(/FROM "media_collections".*"artist_key" =/) }
      assert queries.any? { |sql| sql.match?(/FROM "media_items".*"artist_key" =/) }

      get music_artist_path(nombre: "Árbol")
      assert_response :success
      assert_select ".artist-discography .card-title", text: "Colaboración", count: 1
      get music_artist_path(nombre: "Árbol / Stra")
      assert_response :not_found
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
  end

  test "reindex and individual catalog edits preserve the credit lookup invariant" do
    Dir.mktmpdir do |root|
      source = MediaSource.new(location: root)
      add_file(root, "Music/Artista/Disco/01 Tema.flac")
      add_file(root, "Music/Artista/Disco/album.nfo", "<album><artist>Órbita</artist></album>")
      LibraryScan.new(source).call
      item = MediaItem.in_source(source).sole
      album = MediaCollection.in_source(source).sole
      assert_equal ["órbita", "órbita"], [item.artist_key, album.artist_key]

      add_file(root, "Music/Artista/Disco/album.nfo", "<album><artist>Árbol  /  Στέλλα</artist></album>")
      LibraryScan.new(source).call
      assert_equal ["árbol / στέλλα", "árbol / στέλλα"], [item.reload.artist_key, album.reload.artist_key]
      assert_equal [album], MediaCollection.in_source(source).credited_to(ArtistCredit.new("ÁRBOL / ΣΤΈΛΛΑ")).to_a

      item.update!(artist: "  Straße   /  Sol  ")
      assert_equal "strasse / sol", item.reload.artist_key
      album.update!(artist: nil)
      assert_nil album.reload.artist_key
      assert_empty MediaCollection.in_source(source).credited_to(ArtistCredit.new("   "))
    end
  end

  private

  def add_file(root, relative, contents = "media")
    path = Pathname(root).join(relative)
    path.dirname.mkpath
    path.write(contents)
  end
end
