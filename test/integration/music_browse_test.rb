require "test_helper"
require "tmpdir"

class MusicBrowseTest < ActionDispatch::IntegrationTest
  test "links to an artist's discography and queues available tracks in album order" do
    with_library do |root|
      add_file(root, "Música/Zona (2001)/CD1/01 Inicio.flac")
      add_file(root, "Música/Zona (2001)/CD1/02 Invitada.flac")
      add_file(root, "Música/Zona (2001)/CD1/02 Invitada.nfo", "<song><artist>Otra voz</artist></song>")
      add_file(root, "Música/Zona (2001)/CD2/01 Cierre.flac")
      add_file(root, "Música/Zona (2001)/CD2/02 Retirada.flac")
      add_file(root, "Música/Zona (2001)/album.nfo", "<album><artist>Órbita / A.V.</artist></album>")
      add_file(root, "Archivo/Amanecer (2010)/01 Regreso.mp3")
      add_file(root, "Archivo/Amanecer (2010)/album.nfo", "<album><artist>órbita  /  a.v.</artist></album>")
      add_file(root, "Música/Suelta.flac")
      add_file(root, "Música/Suelta.nfo", "<song><artist>Órbita / A.V.</artist></song>")
      add_file(root, "Música/Sin disco.flac")
      add_file(root, "Música/Sin disco.nfo", "<song><artist>Solista</artist></song>")
      add_file(root, "Música/Otro artista/Aparte (2005)/01 Ajena.flac")
      LibraryScan.new.call
      tracks = MediaItem.in_source(MediaSource.new).index_by(&:title)
      tracks.fetch("Retirada").update!(available: false)
      first = tracks.fetch("Inicio")
      first_album = first.media_collection
      last_album = tracks.fetch("Regreso").media_collection
      foreign_album = first_album.dup
      foreign_album.update!(source_key: "other-library", title: "Fuera de la biblioteca")
      path = music_artist_path(nombre: "órbita / a.v.")

      get path
      assert_redirected_to sign_in_path
      sign_in("Ana")
      post media_activity_path(first), params: { position: 23, duration: 60 }, as: :json

      get browse_path(tipo: "music", vista: "artist", categoria: "Música")
      assert_select ".catalog-section h2 a[href=?]", path, text: "Órbita / A.V."

      get path, headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_equal "órbita / a.v.", css_select("h1").first.text.downcase
      assert_select ".artist-heading .detail-meta", text: "2 álbumes"
      assert_select 'button[data-album-play][data-play-label="Reproducir todos los álbumes"]'
      assert_equal ["Zona", "Amanecer"], css_select(".media-album .card-title").map(&:text)
      assert_select ".media-track .card-title", text: "Suelta", count: 1

      queued = css_select("[data-audio-track]")
      assert_equal ["Inicio", "Invitada", "Cierre", "Regreso"], queued.map { |track| track["data-title"] }
      assert_equal ["Zona", "Zona", "Zona", "Amanecer"], queued.map { |track| track.parent["data-release-title"] }
      assert_equal "Otra voz", queued[1]["data-artist"]
      assert_equal "23.0", queued.first["data-resume"]
      assert_equal collection_art_path(first_album), queued.first.parent["data-release-cover"]
      assert_equal collection_art_path(last_album), queued.last.parent["data-release-cover"]

      get media_collection_path(first_album)
      assert_select ".album-meta a[href=?]", path
      get media_item_path(tracks.fetch("Suelta"))
      assert_select ".detail-meta a[href=?]", path

      get music_artist_path(nombre: "Solista"), headers: { "Accept-Language" => "en" }
      assert_response :success
      assert_select "h1", text: "Solista"
      assert_select ".media-track .card-title", text: "Sin disco"
      assert_select "button[data-album-play]", count: 0

      get music_artist_path(nombre: "Órbita")
      assert_response :not_found
    end
  end

  private

  def with_library
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir do |root|
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      yield Pathname(root)
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
  end

  def add_file(root, relative, content = "media")
    path = root.join(relative)
    path.dirname.mkpath
    path.write(content)
  end

  def sign_in(name)
    profile = Profile.create!(name: name)
    post sign_in_path, params: { profile_id: profile.id }
    profile
  end
end
