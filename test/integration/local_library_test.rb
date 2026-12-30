require "test_helper"
require "open3"
require "tmpdir"

class LocalLibraryTest < ActionDispatch::IntegrationTest
  test "indexes one source and streams authenticated byte ranges with isolated activity" do
    with_library do |source, root|
      relative_path = "Música/Artista/Álbum/01 Canción.mp3"
      path = Pathname(root).join(relative_path)
      FileUtils.mkdir_p(path.dirname)
      File.binwrite(path, "0123456789")

      assert_equal 1, LibraryScan.new(source).call
      track = MediaItem.in_source(source).sole
      assert_equal ["Canción", "Artista", "Álbum"], [track.title, track.artist, track.media_collection.title]
      assert_equal 1, LibraryScan.new(source).call
      assert_equal track.id, MediaItem.in_source(source).sole.id

      get media_stream_path(track), headers: { "Range" => "bytes=2-5" }
      assert_redirected_to sign_in_path
      get history_path
      assert_redirected_to sign_in_path

      post sign_up_path, params: { profile: { name: "Julia", avatar: "fox", password: "verification-1234" } }
      assert_redirected_to catalog_home_path
      get media_stream_path(track), headers: { "Range" => "bytes=2-5" }
      assert_response :partial_content
      assert_equal "2345", response.body
      assert_equal "bytes 2-5/10", response.headers["Content-Range"]

      post favorite_media_path(track)
      post media_activity_path(track), params: { position: 0, duration: 100 }, as: :json
      get history_path
      assert_select ".history-list li", count: 0

      post media_activity_path(track), params: { position: 22, duration: 100 }, as: :json
      assert_response :no_content
      get history_path
      assert_select ".history-list a[href=?]", media_item_path(track, reproducir: 1), text: /Canción.*22 % reproducido/m
      get favorites_path
      assert_select ".media-card", text: /Canción/

      other = open_session
      other.post sign_up_path, params: { profile: { name: "Ramiro", avatar: "frog", password: "verification-5678" } }
      other.get favorites_path
      other.assert_select ".media-card", count: 0
      other.get history_path
      other.assert_select ".history-list li", count: 0
      assert_equal 22.0, Profile.find_by!(name: "Julia").media_activities.sole.position

      File.delete(path)
      assert_equal 0, LibraryScan.new(source).call
      assert_empty MediaItem.in_source(source)
      assert MediaActivity.exists?(media_item: track)
      get history_path
      assert_select ".history-list .track-link", text: /Canción.*No disponible/m
      assert_select ".history-list a", count: 0
    end
  end

  test "serves original video and audio directly, including formats that required preparation" do
    with_library do |source, root|
      film_file = Pathname(root).join("Aurora (2020).mkv")
      album = Pathname(root).join("Música/Artista/Álbum")
      album.mkpath
      audio_file = album.join("02 Tema.M4A")
      File.binwrite(album.join("01 Introducción.flac"), "first track")
      File.binwrite(audio_file, "original audio")
      assert system("ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "color=s=32x32:d=1",
        "-c:v", "libvpx", "-threads", "1", film_file.to_s)
      File.write(film_file.sub_ext(".es.vtt"), "WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nHola\n")
      LibraryScan.new(source).call
      film = MediaItem.in_source(source).find_by!(kind: "movie")
      track = MediaItem.in_source(source).find_by!(track: 2)
      profile = Profile.create!(name: "Julia")
      post sign_in_path, params: { profile_id: profile.id }

      [[film, film_file, "video/matroska"], [track, audio_file, "audio/mp4"]].each do |item, file, media_type|
        original = file.binread
        get media_stream_path(item)
        assert_response :success
        assert_equal media_type, response.media_type
        assert_equal original, response.body.b

        get media_stream_path(item), headers: { "Range" => "bytes=2-6" }
        assert_response :partial_content
        assert_equal "bytes 2-6/#{original.bytesize}", response.headers["Content-Range"]
        assert_equal original.byteslice(2, 5), response.body.b
      end

      get media_item_path(film, reproducir: 1, adaptar: 1), headers: { "Accept-Language" => "es" }
      assert_select "video:not([controls])[src=?] track[kind=subtitles]", media_stream_path(film)
      assert_select "noscript a[download][href=?]", media_stream_path(film)
      assert_select "[data-music-session][hidden]"
      assert_select ".playback-header a[data-remote-return][href=?]", media_item_path(film)
      assert_select "[data-video-controls]" do
        assert_select "[data-video-volume], [data-video-mute]", count: 0
        assert_select "button[data-remote-focus][data-video-toggle]"
        assert_select 'button[data-video-seek="-10"]'
        assert_select 'button[data-video-seek="10"]'
        assert_select 'input[type="range"][data-video-timeline]'
        assert_select "button[data-video-subtitle]", text: "Español"
        assert_select 'button[data-video-fullscreen]'
      end
      assert_select "[data-prepare]", count: 0

      get media_collection_path(track.media_collection)
      assert_select "h1", text: "Álbum"
      assert_select '.main-nav a[aria-current="page"]', text: "Música"
      assert_select "[data-site-page] audio", count: 0
      assert_select "[data-music-session] audio[data-music-audio]:not([src])"
      assert_select "a[data-audio-track][href=?]", media_item_path(track, reproducir: 1)
      assert_select "a[data-audio-track][aria-current]", count: 0
      assert_select ".album-view header img[src=?]", collection_art_path(track.media_collection)
      assert_select ".album-actions button[data-queue-add-all][aria-label=?]", "Encolar al final", text: "", count: 1 do
        assert_select "svg", count: 1
      end
      assert_select ".album-view .album-tracks li[data-queue-source] > a[data-audio-track] + button[data-queue-add]", count: 2
      assert_select "button[data-queue-toggle][aria-controls=album-play-queue][aria-expanded=false]"
      assert_select "#album-play-queue[hidden] template button[data-queue-action=remove]"
      assert_select "#album-play-queue[hidden] template button[data-queue-action=move][aria-pressed=false]"

      get media_item_path(track, reproducir: 1)
      assert_select "h1", text: "Álbum"
      assert_select '.main-nav a[aria-current="page"]', text: "Música"
      assert_select ".album-view h2", text: "En reproducción", count: 0
      assert_select "[data-music-session] audio[data-music-audio][hidden]:not([controls])[src=?]", media_stream_path(track)
      assert_select "[data-music-session] noscript a[download][href=?]", media_stream_path(track)
      assert_select "[data-album-dock] [data-audio-volume], [data-album-dock] [data-audio-mute]", count: 0
      assert_select "[data-audio-track][data-stream-url]", count: 2
      assert_select "[data-audio-track][aria-current=true][data-stream-url=?]", media_stream_path(track)
      assert_select "a[download=?][href=?]", audio_file.basename.to_s, media_stream_path(track)

      get favorites_path
      assert_select "[data-music-session] [data-album-dock]"

      post prepare_media_path(film), params: { adaptar: "1" }, as: :json
      assert_equal({ "status" => "ready" }, response.parsed_body)
      get media_status_path(film)
      assert_equal({ "status" => "ready" }, response.parsed_body)
    end
  end

  test "shows file durations for unplayed album tracks before the metadata refresh" do
    with_library do |source, root|
      album_path = Pathname(root).join("Música/Artista/Álbum")
      album_path.mkpath
      audio_input = ["ffmpeg", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "anullsrc=r=8000:cl=mono"]
      assert system(*audio_input, "-t", "61", album_path.join("01 Tema.flac").to_s)
      closing_track_path = album_path.join("02 Cierre.flac").to_s
      assert system(*audio_input, "-t", "2", closing_track_path)
      LibraryScan.new(source).call
      first, last = MediaItem.in_source(source).in_playback_order.to_a
      assert_nil first.file_metadata
      assert_nil last.file_metadata

      profile = Profile.create!(name: "Julia")
      post sign_in_path, params: { profile_id: profile.id }
      get media_collection_path(first.media_collection)
      assert_response :success
      assert_select "#album-track-#{first.id} [data-track-time]", text: "1:01"
      assert_select "#album-track-#{last.id} [data-track-time]", text: "0:02"
      assert_select ".album-meta span", text: "1:03"
      assert_equal 0, MediaProbe.new(source).refresh
      assert_empty profile.media_activities

      metadata = first.reload.file_metadata
      metadata.update!(data: metadata.data.except("format"))
      assert system(*audio_input, "-t", "4", closing_track_path)
      LibraryScan.new(source).call

      get media_item_path(last, reproducir: 1)
      assert_response :success
      assert_select "#album-track-#{first.id} [data-track-time]", text: "1:01"
      assert_select "#album-track-#{last.id} [data-track-time]", text: "0:04"
      assert_select ".album-meta span", text: "1:05"
      assert_in_delta 4.0, last.reload.file_metadata.data.dig("format", "duration").to_f
    end
  end

  test "negotiates authenticated playback and remuxes video with the selected audio on demand" do
    with_library do |source, root|
      file = Pathname(root).join("Faro (2020).mkv")
      assert system("ffmpeg", "-loglevel", "error",
        "-f", "lavfi", "-i", "testsrc2=size=96x64:rate=10:duration=3",
        "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100:duration=3",
        "-f", "lavfi", "-i", "sine=frequency=880:sample_rate=48000:duration=3",
        "-map", "0:v", "-map", "1:a", "-map", "2:a", "-c:v", "libx264", "-threads:v", "1",
        "-g", "10", "-c:a", "ac3", "-metadata:s:a:0", "title=Original", "-metadata:s:a:1", "title=Doblaje",
        file.to_s)

      LibraryScan.new(source).call
      film = MediaItem.in_source(source).sole
      get media_playback_path(film)
      assert_redirected_to sign_in_path
      get media_adapted_stream_path(film, "mp4-lossless")
      assert_redirected_to sign_in_path

      profile = Profile.create!(name: "Julia")
      post sign_in_path, params: { profile_id: profile.id }
      get media_item_path(film, reproducir: 1)
      assert_select "video[data-playback-url=?]", media_playback_path(film)
      assert_select "button[data-video-audio=?][aria-pressed=false]", media_playback_path(film, pista: 2), text: "Doblaje"

      get media_playback_path(film, pista: 2)
      assert_response :success
      candidates = response.parsed_body.fetch("variants")
      assert_equal media_adapted_stream_path(film, "mp4-copy", pista: 2), candidates.first.fetch("url")
      adapted = candidates.find { |candidate| candidate.fetch("type").end_with?(',flac"') }
      assert_equal media_adapted_stream_path(film, "mp4-lossless", pista: 2), adapted.fetch("url")

      get adapted.fetch("url"), params: { inicio: 1.5 }
      assert_response :success
      assert_equal "video/mp4", response.media_type
      assert_equal "no", response.headers["X-Accel-Buffering"]
      assert_in_delta 1, Float(response.headers.fetch("X-Media-Start")), 0.05
      assert_includes response.body.b, "moof".b

      captured = Pathname(root).join("adapted.mp4")
      captured.binwrite(response.body)
      output, status = Open3.capture2("ffprobe", "-v", "error", "-show_streams", "-of", "json", captured.to_s)
      assert status.success?
      video, audio = JSON.parse(output).fetch("streams")
      assert_equal ["h264", 96, 64], video.values_at("codec_name", "width", "height")
      assert_equal ["flac", "48000"], audio.values_at("codec_name", "sample_rate")

      get media_adapted_stream_path(film, "mp4-lossless", pista: 99)
      assert_response :not_found
      get media_stream_path(film)
      assert_equal file.binread, response.body.b
    end
  end

  test "learns from Letterboxd watchlist and does not recommend already viewed titles" do
    with_library do |source, root|
      %w[Pendiente Terminada].each do |title|
        path = Pathname(root).join("Películas", "#{title} (2020)", "#{title}.mp4")
        FileUtils.mkdir_p(path.dirname)
        File.binwrite(path, title)
      end
      LibraryScan.new(source).call
      profile = Profile.create!(name: "Inés", password: "verification-1234",
        letterboxd_import: {
          "watchlist" => [{ "title" => "Pendiente", "year" => 2020 }, { "title" => "Terminada", "year" => 2020 }],
          "watched" => [{ "title" => "Terminada", "year" => 2020 }]
        })
      assert_equal ["Pendiente"], Recommendations.new(profile, MediaItem.in_source(source)).picks.map(&:title)

      post sign_in_path, params: { name: profile.name, password: "verification-1234" }
      get catalog_home_path
      assert_select "#picks-title", count: 0

      other = open_session
      other.post sign_up_path, params: { profile: { name: "Cecilia", avatar: "planet", password: "verification-5678" } }
      other.get catalog_home_path
      other.assert_select "#picks-title", count: 0
    end
  end

  test "shows film synopses in the interface language or English and keeps posters compact" do
    with_library do |source, root|
      File.binwrite(File.join(root, "Aurora (2020).mp4"), "video")
      spanish_synopsis = "Una astrónoma busca una señal. " * 24 + "Su expedición llega al observatorio."
      File.write(File.join(root, "Aurora (2020).nfo"), <<~XML)
        <movie>
          <plot xml:lang="es-AR">#{spanish_synopsis}</plot>
          <plot lang="en">An astronomer searches for a signal.</plot>
          <genre>Ciencia ficción / Drama</genre>
          <genre>Aventura</genre>
        </movie>
      XML
      second_film = File.join(root, "Cielo (2021).mp4")
      File.binwrite(second_film, "video")
      File.utime(Time.at(1), Time.at(1), second_film)
      LibraryScan.new(source).call
      aurora = MediaItem.in_source(source).find_by!(year: 2020)
      cielo = MediaItem.in_source(source).find_by!(year: 2021)
      cielo.update!(wikipedia_synopses: {
        identity: cielo.imdb_identity, imdb_id: "tt1234567", translations: {
          en: { text: "A pilot returns home.", language: "en", article: "Cielo (2021 film)" }
        }
      })

      LibraryScan.new(source).call
      assert_equal "A pilot returns home.", cielo.reload.wikipedia_synopses.dig("translations", "en", "text")

      post sign_up_path, params: { profile: { name: "Julia", avatar: "fox", password: "verification-1234" } }
      spanish_preview = /\AUna astrónoma busca una señal\..*…\z/
      get catalog_home_path, headers: { "Accept-Language" => "es-AR" }
      assert_select ".hero", count: 0
      assert_select ".media-movie .card-description", count: 0
      assert_select ".media-card[href=?] .card-title", media_item_path(aurora), text: aurora.display_title
      assert_select ".media-card[href=?] .card-meta", media_item_path(aurora), count: 0
      assert_select ".media-card[href=?] .card-title", media_item_path(cielo), text: cielo.display_title
      assert_select ".media-card[href=?] .card-meta", media_item_path(cielo), count: 0

      get browse_path(tipo: "movies"), headers: { "Accept-Language" => "es-AR" }
      assert_select '.catalog-section .media-grid[data-remote-grid] a[id][href=?]', media_item_path(aurora)
      assert_select ".hero", count: 0
      assert_select ".media-poster .card-description", count: 0
      assert_select ".media-poster[href=?] .card-title", media_item_path(cielo), text: cielo.display_title
      assert_select ".media-poster[href=?] .card-meta", media_item_path(cielo), count: 0

      [catalog_search_path(q: "Aurora"), browse_path(tipo: "movies", categoria: "Drama"), catalog_home_path(categoria: "2020")].each do |path|
        get path, headers: { "Accept-Language" => "es-AR" }
        assert_response :success
        assert_select ".media-poster[href=?] .card-title", media_item_path(aurora), text: aurora.display_title
        assert_select ".media-poster[href=?] .card-meta", media_item_path(aurora), count: 0
        assert_select ".media-poster .card-description", count: 0
      end

      get media_item_path(aurora), headers: { "Accept-Language" => "en-US" }
      assert_select ".detail-meta", text: /2020/
      assert_select ".screen-overview .detail-description[lang='en']", text: "An astronomer searches for a signal."
      assert_select ".film-synopsis", count: 0

      get media_item_path(aurora), headers: { "Accept-Language" => "es-AR" }
      assert_select ".screen-overview .film-synopsis" do
        assert_select ".synopsis-preview[lang='es']", text: spanish_preview
        assert_select "details:not([open]) > summary .synopsis-more", text: "Ver más"
        assert_select "details > summary .synopsis-less", text: "Ver menos"
        assert_select "details > .detail-description[lang='es']", text: spanish_synopsis
      end

      get media_item_path(cielo), headers: { "Accept-Language" => "es" }
      assert_select ".detail-description[lang='en']", text: "A pilot returns home."
      assert_select '.synopsis-source a[href="https://en.wikipedia.org/wiki/Cielo_%282021_film%29"]', text: "Extracto de Wikipedia"

      post media_activity_path(cielo), params: { position: 22, duration: 100 }, as: :json
      post media_activity_path(aurora), params: { position: 22, duration: 100 }, as: :json
      get history_path, headers: { "Accept-Language" => "es" }
      assert_select ".history-title .history-description[lang='en']", text: "A pilot returns home."
      assert_select ".history-title .history-description[lang='es']", text: spanish_preview

      cielo.update!(year: 2022)
      get media_item_path(cielo)
      assert_select ".detail-description", count: 0
    end
  end

  test "imports Wikipedia synopses by title and release year when IMDb is unavailable" do
    with_library do |source, root|
      File.binwrite(File.join(root, "Aurora (2020).mp4"), "video")
      LibraryScan.new(source).call
      film = MediaItem.in_source(source).sole

      importer = WikipediaFilmSynopses.new(source)
      importer.define_singleton_method(:json) do |_url, **parameters|
        if parameters[:generator] == "search"
          pages = [
            { "title" => "Aurora (película de 1980)", "extract" => "Aurora es una película de 1980." },
            { "title" => "Aurora (película de 2020)", "extract" => "Aurora es una película de 2020.",
              "langlinks" => [{ "lang" => "en", "title" => "Aurora (2020 film)" }] },
            { "title" => "Aurora", "extract" => "Aurora puede referirse a una película de 2020.",
              "pageprops" => { "disambiguation" => "" } }
          ]
        else
          title = parameters.fetch(:titles)
          extracts = {
            "Aurora (película de 2020)" => "Aurora es una película de 2020.\n\n== Argumento ==\n\nUna astrónoma busca una señal.",
            "Aurora (2020 film)" => "An astronomer searches for a signal."
          }
          pages = [{ "title" => title, "extract" => extracts.fetch(title) }]
        end
        { "query" => { "pages" => pages } }
      end

      assert_equal 1, importer.import
      translations = film.reload.wikipedia_synopses.fetch("translations")
      assert_equal "Una astrónoma busca una señal.", translations.dig("es", "text")
      assert_equal "An astronomer searches for a signal.", translations.dig("en", "text")
    end
  end

  test "imports vertical posters for movies and series and serves the same images on their details" do
    with_library do |source, root|
      root = Pathname(root)
      movie_file = root.join("Películas/Faro (2020)/Faro.mp4")
      landscape_file = root.join("Películas/Isla (2020)/Isla.mp4")
      episode_file = root.join("Series/Órbita (2024)/S01E01.mp4")
      video_file = root.join("Documentales/Grabación.mp4")
      extra_file = movie_file.dirname.join("Extras/Documental.mp4")
      [movie_file, landscape_file, episode_file, video_file, extra_file].each do |file|
        file.dirname.mkpath
        file.binwrite("video")
      end
      movie_file.dirname.join("Faro.nfo").write('<movie><uniqueid type="imdb">tt1234567</uniqueid></movie>')

      portrait = root.join("portrait.png")
      landscape = landscape_file.dirname.join("poster.png")
      [[portrait, "32x48"], [landscape, "48x32"]].each do |file, size|
        assert system("ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "color=s=#{size}",
          "-frames:v", "1", "-threads", "1", file.to_s)
      end
      LibraryScan.new(source).call

      importer = CommercialPosters.new(source)
      importer.define_singleton_method(:get) do |_host, resource|
        case resource
        when "/poster/medium/tt1234567/img", "/poster/medium/tt1234568/img"
          ["200", portrait.binread]
        when %r{\A/catalog/series/}
          ["200", { metas: [
            { id: "tt1234569", name: "Órbita", type: "series", releaseInfo: "2012" },
            { id: "tt1234568", name: "Órbita", type: "series", releaseInfo: "2024" }
          ] }.to_json]
        else
          ["404", nil]
        end
      end
      assert_equal 2, importer.import
      assert_equal 0, importer.import

      movie = MediaItem.in_source(source).find_by!(title: "Faro")
      without_poster = MediaItem.in_source(source).find_by!(title: "Isla")
      series = MediaCollection.in_source(source).find_by!(title: "Órbita")
      video = MediaItem.in_source(source).find_by!(title: "Grabación")
      post sign_up_path, params: { profile: { name: "Julia", avatar: "fox", password: "verification-1234" } }
      get catalog_home_path(categoria: HomeCatalog::ALL_KEY)
      assert_select ".media-card.media-poster", count: 3
      assert_select ".media-video:not(.media-poster)", count: 2
      assert_select ".media-video:not(.media-poster)[href=?] img", media_item_path(video), count: 0
      assert_select ".media-movie.media-poster img[src=?]", media_art_path(movie, poster: 1)
      assert_select ".media-series.media-poster img[src=?]", collection_art_path(series, poster: 1)

      get media_item_path(movie)
      assert_select ".detail-poster img[src=?]", media_art_path(movie, poster: 1)
      get media_collection_path(series)
      assert_select ".detail-poster img[src=?]", collection_art_path(series, poster: 1)
      [media_art_path(movie, poster: 1), collection_art_path(series, poster: 1)].each do |image_path|
        get image_path
        assert_response :success
        assert_equal "image/png", response.media_type
        assert_equal portrait.binread, response.body
      end
      get media_art_path(without_poster, poster: 1)
      assert_response :success
      assert_equal "image/png", response.media_type
      assert_equal landscape.binread, response.body
    end
  end

  test "replaces truncated Wikipedia excerpts in the database with the complete text" do
    with_library do |source, root|
      File.binwrite(File.join(root, "Aurora (2020).mp4"), "video")
      LibraryScan.new(source).call
      film = MediaItem.in_source(source).sole
      title = "Aurora (película de 2020)"
      synopsis = "Una astrónoma busca una señal. " * 24 + "Su expedición llega al observatorio."
      film.update!(wikipedia_synopses: {
        identity: film.imdb_identity, imdb_id: nil, translations: {
          es: { text: synopsis.truncate(650), language: "es", article: title }
        }
      })

      importer = WikipediaFilmSynopses.new(source)
      importer.define_singleton_method(:json) do |_url, **parameters|
        article = { "title" => parameters.fetch(:titles), "extract" => "== Argumento ==\n\n#{synopsis}" }
        { "query" => { "pages" => [article] } }
      end

      assert_equal 1, importer.import
      assert_equal synopsis, film.reload.wikipedia_synopses.dig("translations", "es", "text")
      assert_equal 0, importer.import
    end
  end

  test "persists film sources and displays their scores and direct links" do
    with_library do |source, root|
      File.binwrite(File.join(root, "Aurora (2020).mp4"), "video")
      LibraryScan.new(source).call
      film = MediaItem.in_source(source).sole
      film.create_imdb_title_match!(imdb_id: "tt1234567", media_identity: film.imdb_identity, rating: 7.8)
      entity = "http://www.wikidata.org/entity/"
      common = { "localId" => film.id.to_s, "film" => "#{entity}Q123", "rottenTomatoes" => "m/aurora",
        "letterboxd" => "aurora" }
      tomatometer = common.merge("provider" => "#{entity}Q105584", "method" => "#{entity}Q108403393")
      importer = WikidataFilmSources.new(source)
      importer.define_singleton_method(:query) do |sparql|
        raise "Missing IMDb identifier" unless sparql.include?("tt1234567")

        [
          tomatometer.merge("score" => "80%", "date" => "2020-05-01T00:00:00Z"),
          tomatometer.merge("score" => "91%", "date" => "2021-05-01T00:00:00Z"),
          common.merge("provider" => "#{entity}Q105584", "method" => "#{entity}Q108403540", "score" => "8.8/10"),
          common.merge("provider" => "#{entity}Q18709181", "score" => "3.8/5")
        ]
      end

      assert_equal 1, importer.refresh
      assert_equal 1, importer.refresh
      assert_equal 2, film.film_sources.count
      assert_equal 91, film.external_film_sources.fetch("rotten_tomatoes").rating
      LibraryScan.new(source).call

      post sign_up_path, params: { profile: { name: "Julia", avatar: "fox", password: "verification-1234" } }
      get media_item_path(film)
      assert_response :success
      assert_select ".screen-overview .film-score .imdb-mark[aria-hidden='true']", text: "IMDb"
      assert_select ".film-score .imdb-mark", count: 1
      assert_select ".film-score strong", text: "7,8/10"
      assert_select '.movie-external-scores a[href="https://letterboxd.com/film/aurora/"] strong', text: "3,8/5"
      assert_select '.movie-external-scores a[href="https://www.rottentomatoes.com/m/aurora"] strong', text: "91%"
      assert_select '.tomatometer-score[aria-label="Rotten Tomatoes: 91%"] svg.tomatometer-icon[aria-hidden=true]', count: 1
      assert_select ".movie-external-scores time[datetime='2021-05-01']", count: 0
      assert_equal Date.new(2021, 5, 1), film.reload.external_film_sources.fetch("rotten_tomatoes").rating_date
      assert_select '.movie-overview a[href="https://www.wikidata.org/wiki/Q123"]'
    end
  end

  private

  def with_library
    Dir.mktmpdir("melotron-library") do |root|
      original = ENV["MELOTRON_MEDIA_SOURCE"]
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      yield MediaSource.new, root
    ensure
      ENV["MELOTRON_MEDIA_SOURCE"] = original
    end
  end
end
