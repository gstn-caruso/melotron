require "test_helper"
require "tmpdir"

class MusicBrowseTest < ActionDispatch::IntegrationTest
  test "groups albums and standalone tracks by artist and release year" do
    with_library do |root|
      add_file(root, "Música/Álvaro/Amanecer (2020)/01 Tema.flac")
      add_file(root, "Música/Álvaro/Bandas (2020)/01 Tema.flac")
      add_file(root, "Archivo/álvaro/Salida (2008)/01 Tema.flac")
      add_file(root, "Archivo/álvaro/Salida (2008)/album.nfo", "<album><genre>Jazz fusion</genre></album>")
      add_file(root, "Música/Álvaro/Antología/01 Tema.flac")
      add_file(root, "Música/Zeta/Noche (2020)/01 Tema.flac")
      add_file(root, "Música/01 Sola.flac")
      add_file(root, "Música/01 Sola.nfo", "<song><artist>Álvaro</artist><year>2003</year></song>")
      add_file(root, "Música/02 Anónima.flac")
      add_file(root, "Música/03 Apunte.flac")
      add_file(root, "Música/03 Apunte.nfo", "<song><artist>Álvaro</artist></song>")
      LibraryScan.new.call
      sign_in("Ana")

      get browse_path(tipo: "music"), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select 'select#browse-music-view option[selected][value="artist"]', text: "Por artista"
      assert_select "select#browse-music-view[data-remote-focus]"
      headings = css_select(".catalog-section > .section-head > h2").map { |heading| heading.text.downcase }
      assert_equal ["álvaro", "zeta", "artista desconocido"], headings
      assert_equal ["Salida", "Amanecer", "Bandas", "Antología", "Apunte", "Sola"],
        css_select(".catalog-section").first.css(".card-title").map(&:text)
      assert_select ".media-track .card-title", text: "Tema", count: 0

      get browse_path(tipo: "music", vista: "year"), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select 'select#browse-music-view option[selected][value="year"]', text: "Por año"
      assert_equal ["2020", "2008", "2003", "Año desconocido"], css_select(".catalog-section > .section-head > h2").map(&:text)
      assert_equal ["Amanecer", "Bandas", "Noche"], css_select(".catalog-section").first.css(".card-title").map(&:text)
      assert_equal "Sola", css_select(".catalog-section")[2].at_css(".card-title").text

      assert_select 'select#browse-genre option', text: "Todos los géneros"
      assert_select 'select#browse-genre option', text: "Jazz y blues"
      assert_select 'select#browse-genre option', text: "Archivo", count: 0

      get browse_path(tipo: "music", vista: "year", categoria: "Jazz y blues")
      assert_select ".catalog-section > .section-head > h2", text: "2008"
      assert_select ".media-card", count: 1
      view_form = css_select("form.catalog-native-filter").find { |form| form.at_css("select#browse-music-view") }
      assert_equal "Jazz y blues", view_form.at_css("input[name=categoria]")["value"]
      assert view_form.at_css("option[value=recent]")

      get music_artist_path(nombre: "álvaro", decada: "sin-fecha"), headers: { "Accept-Language" => "es" }
      assert_select '.artist-discography [aria-current="true"]', text: "Año desconocido"
      assert_select ".artist-discography .card-title", text: "Antología", count: 1
    end
  end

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

      get browse_path(tipo: "music")
      assert_select ".catalog-section h2 a[href=?]", path, text: "Órbita / A.V."

      get path, headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_equal "órbita / a.v.", css_select("h1").first.text.downcase
      assert_select ".artist-discography .section-head p", text: "2 álbumes"
      assert_select ".artist-facts dd", text: "5"
      assert_select ".artist-top h2", text: "Para empezar"
      assert_select 'button[data-album-play][data-play-label="Reproducir todos los álbumes"]'
      assert_select '.detail-actions a[href="#artist-discography"]', count: 0
      assert_select 'button[data-playlist-shuffle][aria-label="Reproducción aleatoria"]', text: "", count: 1
      assert_select 'button[data-queue-add-all][aria-label="Encolar al final"]', text: "", count: 1
      assert_equal ["Zona", "Amanecer"], css_select(".media-album .card-title").map(&:text)
      assert_select ".media-track .card-title", text: "Suelta", count: 1

      queued = css_select("[data-audio-track]:not([data-playlist-extra])")
      assert_equal ["Inicio", "Invitada", "Cierre", "Regreso"], queued.map { |track| track["data-title"] }
      assert_equal ["Zona", "Zona", "Zona", "Amanecer"], queued.map { |track| track.parent["data-release-title"] }
      assert_equal "Otra voz", queued[1]["data-artist"]
      assert_equal "23.0", queued.first["data-resume"]
      assert_equal collection_art_path(first_album), queued.first.parent["data-release-cover"]
      assert_equal collection_art_path(last_album), queued.last.parent["data-release-cover"]
      assert_select '[data-release-cover=?] [data-playlist-extra][data-title="Suelta"]', media_art_path(tracks.fetch("Suelta"))

      get music_artist_path(nombre: "órbita / a.v.", decada: "2010"), headers: { "Accept-Language" => "es" }
      assert_select '.artist-discography [aria-current="true"]', text: "2010–2019"
      assert_select ".artist-discography .card-title", text: "Amanecer", count: 1
      assert_select ".artist-discography .card-title", text: "Zona", count: 0
      assert_select "[data-audio-track]", count: 5

      get media_collection_path(first_album)
      assert_select ".album-meta a[href=?]", path
      get media_item_path(tracks.fetch("Suelta"))
      assert_select ".detail-meta a[href=?]", path

      get music_artist_path(nombre: "Solista"), headers: { "Accept-Language" => "en" }
      assert_response :success
      assert_select "h1", text: "Solista"
      assert_select ".media-track .card-title", text: "Sin disco"
      assert_select "button[data-album-play]", count: 0
      assert_select "button[data-playlist-shuffle]"
      assert_select "button[data-queue-add-all]"
      assert_select '[data-playlist-extra][data-title="Sin disco"]'

      get music_artist_path(nombre: "Órbita")
      assert_response :not_found
    end
  end

  test "ranks available artist tracks by completed listens in the current profile" do
    with_library do |root|
      add_file(root, "Música/Artista/Disco (1994)/01 Inicio.flac")
      add_file(root, "Música/Artista/Disco (1994)/02 Final.flac")
      add_file(root, "Música/Artista/Disco (1994)/03 Parcial.flac")
      add_file(root, "Música/Artista/Disco (1994)/04 Retirada.flac")
      add_file(root, "Música/Artista/Disco (1994)/album.nfo", "<album><genre>Folklore</genre><review>Notas del disco</review></album>")
      add_file(root, "Música/Suelta.flac")
      add_file(root, "Música/Suelta.nfo", "<song><artist>Artista</artist></song>")
      LibraryScan.new.call
      tracks = MediaItem.in_source(MediaSource.new).index_by(&:title)
      path = music_artist_path(nombre: "artista")
      other_profile = sign_in("Otro perfil")
      finish = ->(title, profile, token) { playback_evidence(tracks.fetch(title), profile: profile, id: token * 32,
        duration: 60, ranges: [[0, 45_000]]).merge(position: 45) }
      post media_activity_path(tracks.fetch("Inicio")), params: finish.call("Inicio", other_profile, "a"), as: :json
      profile = sign_in("Ana")
      post media_activity_path(tracks.fetch("Parcial")), params: { position: 30, duration: 60 }, as: :json
      post media_activity_path(tracks.fetch("Final")), params: finish.call("Final", profile, "a"), as: :json
      post media_activity_path(tracks.fetch("Retirada")), params: finish.call("Retirada", profile, "b"), as: :json
      %w[a b].each do |token|
        post media_activity_path(tracks.fetch("Suelta")), params: finish.call("Suelta", profile, token), as: :json
      end
      tracks.fetch("Retirada").update!(available: false)

      get path, headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".catalog-detail-page .detail-overview .detail-cover img[src=?]", collection_art_path(tracks.fetch("Inicio").media_collection)
      assert_select ".page-backdrop", count: 0
      assert_select ".topbar .main-nav:not(.glass-surface)"
      assert_select ".detail-overview .detail-meta", text: "Artista · Folklore"
      assert_select ".artist-top h2", text: "Top de canciones"
      assert_equal %w[Suelta Final], css_select(".artist-track-name strong").map(&:text)
      assert_select ".artist-top-track[href=?]", media_item_path(tracks.fetch("Suelta"), reproducir: 1), text: /2 escuchas/
      assert_select ".artist-discography .card-description", text: "Notas del disco"
      assert_select ".artist-discography .card-meta", text: "1994 · 3 pistas"
      assert_select 'progress#artist-listening-progress[value="2"][max="4"]'
    end
  end

  test "shows each recently heard album once and uses only the current profile and available music" do
    with_library do |root|
      add_file(root, "Música/Artista/Disco/01 Inicio.flac")
      add_file(root, "Música/Artista/Disco/02 Final.flac")
      add_file(root, "Música/03 Suelta.flac")
      add_file(root, "Música/04 Ausente.flac")
      add_file(root, "Música/05 Favorita.flac")
      add_file(root, "Archivo/06 Otra.flac")
      add_file(root, "Películas/Faro.mp4")
      LibraryScan.new.call
      items = MediaItem.in_source(MediaSource.new).index_by(&:title)
      sign_in("Ana")
      ["Inicio", "Suelta", "Final", "Ausente", "Faro", "Otra"].each_with_index do |title, index|
        travel_to(Time.utc(2026, 1, 10, 12, index)) do
          post media_activity_path(items.fetch(title)), params: { position: 15, duration: 90 }, as: :json
          assert_response :no_content
        end
      end
      items.fetch("Inicio").update!(genres: ["Rock argentino", "Alternative Rock"])
      items.fetch("Suelta").update!(genres: ["Hard Rock"])
      items.fetch("Otra").update!(genres: ["Argenflac"])
      items.fetch("Ausente").update!(available: false, genres: ["Metal"])
      post favorite_media_path(items.fetch("Favorita"))

      get browse_path(tipo: "music", vista: "recent"), headers: { "Accept-Language" => "en" }
      assert_response :success
      assert_select 'select#browse-music-view option[selected][value="recent"]', text: "Recently played"
      assert_select "[data-browse-favorites], [data-browse-recommendations]", count: 0
      assert_select ".catalog-section .media-grid[data-remote-grid]"
      assert_equal ["Otra", "Disco", "Suelta"], css_select(".catalog-section .media-card .card-title").map(&:text)
      assert_select ".media-album[href=?] time[datetime=?]", media_collection_path(items.fetch("Final").media_collection),
        Time.utc(2026, 1, 10, 12, 2).iso8601

      assert_select 'select#browse-genre option', text: "Rock and metal", count: 1
      assert_select 'select#browse-genre option', text: "Metal", count: 0
      assert_select 'select#browse-genre option', text: "Other", count: 1
      assert_select 'select#browse-genre option', text: /Alternative Rock|Hard Rock|Argenflac/, count: 0
      get browse_path(tipo: "music", vista: "recent", categoria: "Rock and metal"), headers: { "Accept-Language" => "en" }
      assert_equal ["Disco", "Suelta"], css_select(".catalog-section .media-card .card-title").map(&:text)

      sign_in("Luna")
      get browse_path(tipo: "music", vista: "recent"), headers: { "Accept-Language" => "es" }
      assert_select ".empty-state h2", text: "No hay escuchas recientes"
      assert_select ".media-card", count: 0
    end
  end

  test "shows all music results on one page in each view" do
    with_library do |root|
      album_count = 40
      (1..album_count).each do |number|
        add_file(root, "Música/Artista/Disco #{number} (2020)/01 Tema.flac")
      end
      add_file(root, "Archivo/Otro disco (2020)/01 Tema.flac")
      LibraryScan.new.call
      profile = sign_in("Ana")
      track_ids = MediaItem.in_source(MediaSource.new).where(kind: "track", category: "Música").pluck(:id)
      MediaItem.where(id: track_ids).update_all(genres: ["Rock"])
      listened_at = Time.utc(2026, 1, 10, 12)
      profile.media_activities.insert_all!(track_ids.map { |id| { media_item_id: id, played_at: listened_at } })

      get browse_path(tipo: "music")
      assert_select ".media-album", count: album_count + 1
      assert_select ".media-album img[loading=lazy]", count: album_count + 1
      assert_select ".pagination", count: 0

      %w[artist year recent].each do |view|
        get browse_path(tipo: "music", vista: view, categoria: "Rock y metal", pagina: 2), headers: { "Accept-Language" => "es" }
        assert_response :success
        assert_select ".media-card", count: album_count
        assert_select ".pagination", count: 0
      end
    end
  end

  test "shows only the file format on music cards in every browse view" do
    with_library do |root|
      add_file(root, "Música/Artista/Disco (2020)/01 Inicio.flac")
      add_file(root, "Música/Artista/Disco (2020)/02 Cierre.flac")
      add_file(root, "Música/Suelta.mp3")
      LibraryScan.new.call
      tracks = MediaItem.in_source(MediaSource.new).index_by(&:title)
      first = tracks.fetch("Inicio")
      standalone = tracks.fetch("Suelta")
      first.create_file_metadata!(byte_size: first.byte_size, file_modified_at: first.file_modified_at, data: {
        streams: [{ codec_type: "audio", codec_name: "flac", sample_rate: "44100", bits_per_raw_sample: "16" }],
        format: { bit_rate: "840000" }
      })

      sign_in("Ana")
      [first, standalone].each do |track|
        post media_activity_path(track), params: { position: 5, duration: 60 }, as: :json
      end

      %w[artist year recent].each do |view|
        get browse_path(tipo: "music", vista: view), headers: { "Accept-Language" => "es" }
        assert_response :success
        assert_select ".media-album[href=?] .card-audio-meta", media_collection_path(first.media_collection), text: "FLAC"
        assert_select ".media-track[href=?] .card-audio-meta", media_item_path(standalone), text: "MP3"
        assert_select ".card-audio-meta", count: 2
      end

      get catalog_search_path(q: "Suelta"), headers: { "Accept-Language" => "es" }
      assert_select ".media-track[href=?] .card-audio-meta", media_item_path(standalone), text: "MP3"
    end
  end

  test "shows the distinct formats of available tracks in a mixed album" do
    with_library do |root|
      add_file(root, "Música/Artista/Selección/01 Digital.flac")
      add_file(root, "Música/Artista/Selección/02 Copia.MP3")
      add_file(root, "Música/Artista/Selección/03 Retirada.wav")
      LibraryScan.new.call
      MediaItem.in_source(MediaSource.new).find_by!(title: "Retirada").update!(available: false)

      sign_in("Ana")
      get browse_path(tipo: "music"), headers: { "Accept-Language" => "en" }
      assert_response :success
      assert_select ".media-album .card-audio-meta", text: "FLAC / MP3"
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
