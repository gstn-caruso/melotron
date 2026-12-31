require "test_helper"
require "tmpdir"

class CatalogHomeTest < ActionDispatch::IntegrationTest
  test "given catalog entries when opening their details then the navigation marks their category" do
    with_library do |root|
      add_file(root, "Series/Órbita/S01E01 - Caída.mp4")
      add_file(root, "Películas/Faro (1972).mp4")
      add_file(root, "Anime/Luna/S01E01 - Noche.mp4")
      add_file(root, "Música/Artista/Disco/01 Inicio.flac")
      add_file(root, "Música/Suelta.flac")
      add_file(root, "Documentales/Entrevista.mp4")
      add_file(root, "Recitales/Artista - En vivo (2009) - DVD1.mp4")
      add_file(root, "Recitales/Artista - En vivo (2009) - DVD2.mp4")
      add_file(root, "Recitales/Grabación.mp4")
      LibraryScan.new.call

      items = MediaItem.in_source(MediaSource.new)
      episode = items.find_by!(title: "Caída")
      movie = items.find_by!(title: "Faro")
      track = items.find_by!(title: "Inicio")
      loose_track = items.find_by!(title: "Suelta")
      video = items.find_by!(title: "Entrevista")
      concert = items.find_by!(relative_path: "Recitales/Artista - En vivo (2009) - DVD1.mp4")
      concert_video = items.find_by!(title: "Grabación")
      profile = Profile.create!(name: "Navegación de fichas")
      post sign_in_path, params: { profile_id: profile.id }

      pages = [
        [media_collection_path(episode.media_collection), "Series"],
        [media_item_path(episode), "Series"],
        [media_item_path(movie), "Películas"],
        [media_collection_path(items.find_by!(title: "Noche").media_collection), "Series"],
        [media_item_path(items.find_by!(title: "Noche")), "Series"],
        [media_collection_path(track.media_collection), "Música"],
        [media_item_path(loose_track), "Música"],
        [media_item_path(video), "Documentales"],
        [browse_path(tipo: "concerts", recital: concert.id), "Recitales"],
        [media_item_path(concert_video), "Recitales"]
      ]

      pages.each do |path, folder|
        get path
        assert_response :success
        assert_select '.main-nav a[aria-current="page"]', count: 1, text: folder
        assert_select '[data-site-page].catalog-detail-page.cinema-page.catalog-surface.flat-catalog-navigation'
        assert_select '.topbar .main-nav:not(.glass-surface)'
        assert_select '.topbar a[href=?]', catalog_home_path, count: 1
        assert_select '.page-backdrop', count: 0
        assert_select "[data-shelf], [data-shelf-row], [data-scroll], .shelf-row, .shelf-arrow", count: 0
        missing = [media_item_path(episode), media_item_path(items.find_by!(title: "Noche")), media_item_path(video),
          browse_path(tipo: "concerts", recital: concert.id), media_item_path(concert_video)].include?(path)
        assert_select '.detail-overview .detail-cover img', count: (missing ? 0 : 1)
      end
    end
  end

  test "given catalog entries the compact shared header presents the main information and play action" do
    with_library do |root|
      add_file(root, "Series/Órbita/S01E01 - Caída.mp4")
      add_file(root, "Series/Órbita/S01E02 - Regreso.mp4")
      add_file(root, "Recitales/Artista - En vivo (2009) - DVD1.mp4")
      add_file(root, "Recitales/Artista - En vivo (2009) - DVD2.mp4")
      add_file(root, "Documentales/Entrevista.mp4")
      add_file(root, "Música/Artista/Disco/01 Inicio.flac")
      add_file(root, "Música/Artista/Disco/02 Final.flac")
      add_file(root, "Música/Suelta.flac")
      LibraryScan.new.call

      items = MediaItem.in_source(MediaSource.new)
      episode = items.find_by!(title: "Caída")
      concert = items.find_by!(relative_path: "Recitales/Artista - En vivo (2009) - DVD1.mp4")
      video = items.find_by!(title: "Entrevista")
      track = items.find_by!(title: "Inicio")
      loose_track = items.find_by!(title: "Suelta")
      profile = Profile.create!(name: "Fichas")
      post sign_in_path, params: { profile_id: profile.id }

      pages = [
        [media_collection_path(episode.media_collection), "Órbita", /2 episodios/, media_item_path(episode, reproducir: 1, desde_serie: 1, temporada: "1")],
        [media_item_path(episode), "Caída", /T1 · E1/, media_item_path(episode, reproducir: 1)],
        [browse_path(tipo: "concerts", recital: concert.id), "Artista - En vivo", /2 grabaciones/,
          media_item_path(concert, reproducir: 1, de_recital: 1, vista: "artist")],
        [media_item_path(video), "Entrevista", /Documentales/, media_item_path(video, reproducir: 1)],
        [media_collection_path(track.media_collection), "Disco", /2 pistas/, media_item_path(track, reproducir: 1)],
        [media_item_path(loose_track), "Suelta", /FLAC/, media_item_path(loose_track, reproducir: 1)]
      ]

      pages.each do |path, title, metadata, play_path|
        get path, headers: { "Accept-Language" => "es" }
        assert_response :success
        assert_select ".page-backdrop", count: 0
        missing = [media_item_path(episode), browse_path(tipo: "concerts", recital: concert.id), media_item_path(video)].include?(path)
        assert_select ".detail-overview .detail-cover img", count: (missing ? 0 : 1)
        assert_select "main header" do
          assert_select "h1", text: title
          assert_select "p", text: metadata
          assert_select "a[href=?]", play_path, text: /Reproducir/
        end
        if [media_collection_path(track.media_collection), media_item_path(loose_track)].include?(path)
          assert_select ".screen-overview", count: 0
        else
          assert_select ".screen-overview", count: 1
        end
      end
      get media_item_path(video)
      assert_select ".screen-file-details dd", text: "MP4"
      assert_select ".screen-overview .format", count: 0
    end
  end

  test "shows the indexed folders and puts secondary links in browse" do
    with_library do |root|
      add_file(root, "Series/Faro/S01E01.mp4")
      add_file(root, "Series/S01E02.mp4")
      add_file(root, "RECITALES/Grabación.mp4")
      add_file(root, "Documentales/Entrevista.mp4")
      root.join("Música").mkdir
      root.join("Películas").mkdir
      LibraryScan.new.call

      profile = Profile.create!(name: "Navegación")
      post sign_in_path, params: { profile_id: profile.id }
      spanish = { "Accept-Language" => "es" }

      get browse_path(tipo: "music"), headers: spanish
      assert_response :success
      assert_select "header.topbar" do
        assert_select "a, button, input", count: 9
        assert_select "nav > a" do |links|
          assert_equal [
            browse_path(tipo: "movies", carpeta: "Películas"), browse_path(tipo: "series", carpeta: "Series"),
            browse_path(carpeta: "Documentales"), browse_path(tipo: "music", carpeta: "Música"), browse_path(tipo: "concerts", carpeta: "RECITALES"),
            stremio_path, tv_path, catalog_search_path(anchor: "catalog-search")
          ], links.map { |link| link["href"] }
          assert_equal ["Películas", "Series", "Documentales", "Música", "RECITALES", "Stremio", "TV", ""], links.map(&:text)
        end
        assert_select 'a[aria-current="page"]', count: 1, text: "Música"
        assert_select 'a[href^=?]', legacy_browse_path, count: 0
        assert_select '#nav-browse', count: 0
        assert_select 'a.cinema-brand[href=?][aria-label="Melotron, ir a Inicio"]', catalog_home_path, count: 1, text: "Melotron"
        assert_select 'a.cinema-brand[aria-current]', count: 0
        assert_select 'a[aria-label="Buscar"] > svg[aria-hidden="true"]'
      end
      assert_select "main h1.sr-only", text: "Música"
      assert_select '[data-site-page].catalog-surface.flat-catalog-navigation:not(.cinema-page)'
      assert_select '.main-nav:not(.glass-surface)'
      assert_select 'main nav[aria-label="Tipo de contenido"]', count: 0

      get browse_path(tipo: "concerts"), headers: spanish
      assert_response :success
      assert_select '.main-nav a[aria-current="page"]', text: "RECITALES"
      assert_select "main h1.sr-only", text: "Recitales"
      assert_select '[data-site-page].cinema-page.flat-catalog-navigation'
      assert_select '.main-nav:not(.glass-surface)'
      assert_select "main .media-video .card-title", count: 1, text: "Grabación"
      assert_select "main .media-card .card-title", count: 0, text: "Entrevista"

      get browse_path(tipo: "series"), headers: spanish
      assert_select '.main-nav a[aria-current="page"]', text: "Series"
      assert_select "main h1.sr-only", text: "Series"
      assert_select "main .catalog-section h2", text: "Episodios sueltos"
      assert_select "main .catalog-section .media-grid[data-remote-grid]"
      assert_select "main .media-series .card-title", text: "Faro"

      get legacy_browse_path, headers: spanish
      assert_redirected_to catalog_home_path
      follow_redirect!
      assert_response :success
      assert_select "#nav-search[aria-current=page]", count: 0
      get catalog_search_path, headers: spanish
      assert_response :success
      assert_select '#nav-browse', count: 0
      assert_select '#nav-search[aria-current="page"]'
      assert_select "main h1.sr-only", text: "Buscar"
      assert_select "main .media-card", count: 0
      assert_select ".catalog-filter-row form[role=search][action=?] input#catalog-search[name=q]", catalog_search_path
      assert_select "footer .catalog-footer-links a" do |links|
        expected = [favorites_path, catalog_sagas_path, history_path, profiles_path, library_path, catalog_search_path]
        expected << administration_performance_path if MelotronPerformance.enabled?
        assert_equal expected, links.map { |link| link["href"] }
      end

      get catalog_search_path(q: "Faro"), headers: spanish
      assert_select '#nav-search[aria-current="page"]'
      assert_select 'input#catalog-search[value="Faro"]'
      assert_select "main p.muted", text: "Resultados para «Faro»"
    end
  end

  test "refreshes physical folder navigation while combining Anime within logical Movies and Series" do
    with_library do |root|
      add_file(root, "Anime/Luna/S01E01 - Salida.mp4")
      add_file(root, "Anime/Luna/Películas/Luna nueva (2025).mp4")
      add_file(root, "Documental/Charlas/Conversación/Conversación.mp4")
      add_file(root, "Películas/Cine Argentino/Faro (1972)/Faro.mp4")
      add_file(root, "Series/Órbita/S01E01.mp4")
      add_file(root, ".Oculta/Vídeo.mp4")
      add_file(root, "Suelto.mp4")
      root.join("Recitales").mkdir
      root.join("Música").mkdir
      LibraryScan.new.call

      profile = Profile.create!(name: "Carpetas")
      post sign_in_path, params: { profile_id: profile.id }
      get catalog_search_path
      assert_select ".main-nav a:not([aria-label])" do |links|
        assert_equal %w[Películas Series Documental Música Recitales Stremio TV], links.map(&:text)
      end

      get browse_path(carpeta: "Anime")
      assert_redirected_to browse_path(tipo: "series", carpeta: "Series", categoria: "Anime")
      follow_redirect!
      assert_select '.main-nav a[aria-current="page"]', count: 1, text: "Series"
      assert_select '[data-site-page].cinema-page.catalog-surface.flat-catalog-navigation', count: 1
      assert_select '.topbar .main-nav:not(.glass-surface)', count: 1
      assert_select "#browse-genre option[selected][value='Anime']"
      assert_select ".saga-grid", count: 0
      assert_select ".media-grid .media-series .card-title", count: 1, text: "Luna"
      assert_select ".media-grid .card-title", text: /Órbita|Faro|Conversación/, count: 0
      get browse_path(tipo: "movies", carpeta: "Películas", categoria: "Anime")
      assert_select ".media-grid .media-movie .card-title", count: 1, text: "Luna nueva"
      assert_select ".media-grid .card-title", text: "Faro", count: 0

      get browse_path(tipo: "series", carpeta: "Series", vista: "all")
      assert_select ".media-grid .media-series .card-title", text: "Órbita"
      assert_select ".media-grid .card-title", text: "Luna", count: 1
      assert_select 'form[action=?]', browse_path do |forms|
        form = forms.find { |candidate| candidate.at_css("select#browse-sort") }
        assert_equal "series", form.at_css("input[name=tipo]")["value"]
        assert_equal "Series", form.at_css("input[name=carpeta]")["value"]
        assert form.at_css("option[value=year]")
      end

      get browse_path(carpeta: "Documental")
      assert_select ".media-grid .media-video .card-title", text: "Conversación"
      assert_select '[data-site-page].cinema-page.flat-catalog-navigation'
      assert_select '.main-nav a[aria-current="page"]', count: 1, text: "Documental"
      assert_select '.main-nav:not(.glass-surface)'
      get catalog_home_path(categoria: "anime"), headers: { "Accept-Language" => "es" }
      assert_select '[data-site-page].cinema-page.flat-catalog-navigation'
      assert_select '.topbar a.cinema-brand[aria-current="location"]', count: 1, text: "Melotron"
      assert_select "main h1", text: "Anime"
      assert_select ".media-grid .card-title", text: "Luna"
      assert_select ".media-grid .card-title", text: "Luna nueva"
      assert_select '.main-nav a[aria-current="page"]', count: 0
      get browse_path(tipo: "movies", carpeta: "Películas", vista: "all")
      assert_select ".media-grid .media-movie .card-title", text: "Faro"
      assert_select ".media-grid .media-movie .card-title", text: "Luna nueva"
      assert_select ".media-grid .media-movie .card-title", text: "Suelto", count: 1

      root.join("Documental").rename(root.join("No ficción"))
      LibraryScan.new.call
      get catalog_search_path
      assert_select ".main-nav a", text: "Documental", count: 0
      assert_select ".main-nav a[href=?]", browse_path(carpeta: "No ficción"), text: "No ficción"
      get browse_path(carpeta: "Documental")
      assert_response :not_found
    end
  end

  test "groups concert discs and clips in one concert across the artist and year views" do
    with_library do |root|
      show = "Spinetta y las Bandas Eternas"
      venue = "#{show} - Estadio Vélez"
      add_file(root, "Recitales/#{venue} (2009) - DVD2.mp4")
      add_file(root, "Recitales/#{venue} (2009) - DVD10.mp4")
      add_file(root, "Recitales/#{show}/01 - Luis Alberto Spinetta - Mi Elemento.mkv")
      add_file(root, "Recitales/#{show}/02 - Luis Alberto Spinetta - Tu Vuelo al Fin.mkv")
      add_file(root, "Recitales/#{show}/03 - Invisible - Durazno Sangrando.mkv")
      add_file(root, "Recitales/#{show}/DVD 3 - Extras/Ensayos.mkv")
      add_file(root, "Recitales/Luis Alberto Spinetta - Jardines de ATC (1988).mp4")
      add_file(root, "Recitales/Gustavo Cerati - San Rafael (15.02.2001).mp4")
      add_file(root, "Recitales/Gustavo Cerati - San Rafael 2001 (Audio Consola).mp4")
      LibraryScan.new.call

      profile = Profile.create!(name: "Recitales")
      post sign_in_path, params: { profile_id: profile.id }
      spanish = { "Accept-Language" => "es" }
      get browse_path(tipo: "concerts"), headers: spanish
      assert_response :success
      assert_select 'select#browse-concert-view option[selected][value="artist"]', text: "Por artista"
      assert_select ".catalog-filter-row label[for=browse-concert-view]", text: "Vista de recitales"
      assert_select "[data-browse-favorites], [data-browse-recommendations]", count: 0
      assert_select ".catalog-section .media-grid[data-remote-grid]"
      artist_section = css_select(".catalog-section").find { |section| section.at_css("h2").text == "Luis Alberto Spinetta" }
      assert artist_section
      assert_equal [venue, "Luis Alberto Spinetta - Jardines de ATC"], artist_section.css(".card-title").map(&:text)
      assert_select ".media-card", count: 3

      get browse_path(tipo: "concerts", vista: "year"), headers: spanish
      assert_select 'select#browse-concert-view option[selected][value="year"]', text: "Por año"
      assert_select ".catalog-section > .section-head > h2" do |headings|
        assert_equal %w[2009 2001 1988], headings.map(&:text)
      end
      card = css_select(".catalog-section .media-card").first
      assert_equal venue, card.at_css(".card-title").text
      assert_equal "Luis Alberto Spinetta · 6 grabaciones", card.at_css(".card-meta").text

      get card["href"], headers: spanish
      assert_response :success
      assert_select '.main-nav a[aria-current="page"]', text: "Recitales"
      assert_select "h1", text: venue
      assert_select "a.back-link[href=?]", browse_path(tipo: "concerts", vista: "year", anchor: card["id"])
      recordings = css_select(".concert-recordings .track-link")
      assert_equal ["#{venue} (2009) - DVD2", "#{venue} (2009) - DVD10",
        "01 - Luis Alberto Spinetta - Mi Elemento", "02 - Luis Alberto Spinetta - Tu Vuelo al Fin",
        "03 - Invisible - Durazno Sangrando", "Ensayos"], recordings.map { |link| link.at_css("strong").text }

      get recordings[2]["href"], headers: spanish
      assert_response :success
      video = MediaItem.in_source(MediaSource.new).find_by!(relative_path: "Recitales/#{show}/01 - Luis Alberto Spinetta - Mi Elemento.mkv")
      return_path = browse_path(tipo: "concerts", vista: "year", recital: video.id, anchor: recordings[2]["id"])
      assert_select 'a.video-back[href=?]', return_path, text: "Grabaciones"
      get return_path, headers: spanish
      assert_select "h1", text: venue
    end
  end

  test "groups the whole library without personalized recommendations" do
    with_library(model: "local-test") do |root|
      add_file(root, "Cine Argentino/Faro (1972)/Faro.mp4")
      add_file(root, "Cine Argentino/Faro (1972)/Faro.nfo", "<movie><genre>Acción / Thriller</genre></movie>")
      add_file(root, "Películas/Bruma (2024).mp4")
      add_file(root, "Películas/Desconocida.mp4")
      add_file(root, "Series/Órbita/tvshow.nfo", <<~XML)
        <tvshow>
          <year>2021</year>
          <genre>Ciencia ficción</genre><genre>Drama</genre><genre>Misterio</genre>
          <plot>Una tripulación explora el espacio.</plot>
        </tvshow>
      XML
      add_file(root, "Series/Órbita/S01E01 - Caída.mp4")
      add_file(root, "Series/Órbita/S01E01 - Caída.nfo", "<episodedetails><genre>Science Fiction</genre></episodedetails>")
      add_file(root, "Series/Órbita/S01E02.mp4")
      add_file(root, "Series/Antigua/S01E01.mp4")
      add_file(root, "Animes/Luna/S01E01.mp4")
      add_file(root, "Música/Artista/Álbum/01 Canción.flac")
      add_file(root, "Música/Artista/Álbum/album.nfo", "<album><year>1972</year></album>")
      add_file(root, "Recitales/Grabación.mp4")
      add_file(root, "Charlas/Conversación.mp4")
      add_file(root, "Charlas/Retirada.mp4")
      source = MediaSource.new
      LibraryScan.new(source).call

      catalog_items = MediaItem.in_source(source)
      movie = catalog_items.find_by!(title: "Faro")
      episode = catalog_items.find_by!(title: "Caída")
      series = episode.media_collection
      unavailable_series = MediaCollection.in_source(source).find_by!(title: "Antigua")
      unavailable_series.update!(available: false)
      catalog_items.find_by!(title: "Retirada").update!(available: false)
      track = catalog_items.find_by!(kind: "track")
      video = catalog_items.find_by!(title: "Grabación")
      profile = Profile.create!(name: "Ana", letterboxd_import: {
        "watchlist" => [{ "title" => "Bruma", "year" => 2024 }, { "title" => video.title, "year" => 0 }]
      })
      [episode, track, video].each do |item|
        profile.media_activities.create!(media_item: item, position: 24, duration: 120, played_at: Time.current)
      end
      profile.weekly_editions.create!(source_key: source.key, week: Date.current.beginning_of_week, locale: "es", shelves: [
        { "title" => "Películas y canciones", "ids" => ["m#{movie.id}", "m#{track.id}"] },
        { "title" => "Álbumes", "ids" => ["c#{track.media_collection_id}"] },
        { "title" => "Series para empezar", "ids" => ["c#{series.id}", "c#{unavailable_series.id}"] }
      ])

      post sign_in_path, params: { profile_id: profile.id }
      get catalog_home_path, headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select "#home-catalog-title", text: "Explorá por categoría"
      assert_select ".hero", count: 0
      assert_select '[aria-labelledby="category-argentine_cinema-title"] .card-title', text: "Faro"
      assert_select '[aria-labelledby="category-action_adventure-title"] .card-title', text: "Faro", count: 0
      assert_select '[aria-labelledby="category-suspense-title"] .card-title', text: "Faro", count: 0
      assert_select '[aria-labelledby="category-classics-title"] .card-title', text: "Faro", count: 0
      assert_select '[aria-labelledby="category-2020-title"] .card-title', text: "Bruma"
      assert_select '[aria-labelledby="category-movies-title"] .card-title', text: "Desconocida"
      assert_select '[aria-labelledby="category-anime-title"] .card-title', text: "Luna"
      assert_select '[aria-labelledby="category-series-title"] .media-series.media-poster .card-title', text: "Órbita"
      assert_select '[aria-labelledby="category-sci_fi_fantasy-title"] .card-title', text: "Órbita", count: 1
      assert_select '#category-romance-title', count: 0
      assert_select '[aria-labelledby="continue-title"] a[href=?]', media_item_path(episode), text: /Caída/
      assert_select "#home-favorites-title, #picks-title, .weekly-catalog", count: 0
      assert profile.weekly_editions.exists?
      assert_select '#category-live_music-title', text: "Desde la primera fila"
      assert_select '[aria-labelledby="category-live_music-title"] .media-video .card-title', text: "Grabación"
      assert_select '#category-talks-title', text: "Ideas en voz alta"
      assert_select '[aria-labelledby="category-vintage_albums-title"] .media-album .card-title', text: "Álbum"
      assert_select '.home-catalog-links', count: 0

      assert_select '#home-folders-title, [aria-labelledby="home-folders-title"], a[href="#home-folders-title"]', count: 0
      assert_select '[aria-labelledby^="category-carpeta-"]', count: 0
      assert_select '.main-nav a[href=?]', browse_path(tipo: "music", carpeta: "Música")
      get catalog_home_path(categoria: HomeCatalog.folder_key("Música"))
      assert_select 'a.back-link[href=?]', catalog_home_path
      assert_select "h1", text: "Música"
      assert_select ".media-grid .media-card", count: 1
      assert_select ".media-album .card-title", text: "Álbum"

      get catalog_home_path(categoria: "action_adventure")
      assert_response :success
      assert_select ".media-card .card-title", text: "Faro"
      get catalog_home_path(categoria: HomeCatalog::ALL_KEY)
      assert_select '.topbar a.cinema-brand[aria-current="location"]', count: 1, text: "Melotron"
      assert_select "h1.cinema-browse-title", text: "Todo el catálogo"
      assert_select ".media-track .card-title", text: "Canción"
      assert_select ".media-episode .card-title", text: "Caída"
      assert_select ".media-series .card-title", text: "Antigua", count: 0
      assert_select ".media-card .card-title", text: "Retirada", count: 0

      get browse_path(tipo: "series", categoria: "Ciencia ficción y fantasía"), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select '.media-series.media-poster[href=?]', media_collection_path(series) do
        assert_select ".card-meta", text: "2021 · Ciencia ficción · Drama"
        assert_select ".card-description", count: 0
      end

      get browse_path(tipo: "music")
      assert_select '.media-album .card-title', text: "Álbum"
      get browse_path(tipo: "videos")
      assert_select '.media-video .card-title', text: "Grabación"
    end
  end

  test "features music and generic video even when the index has no films or series" do
    with_library do |root|
      add_file(root, "Música/Artista/Álbum/01 Canción.flac")
      add_file(root, "Documentales/Grabación.mp4")
      LibraryScan.new.call
      profile = Profile.create!(name: "Ana")
      post sign_in_path, params: { profile_id: profile.id }

      get catalog_home_path, headers: { "Accept-Language" => "en" }
      assert_response :success
      assert_select "#featured-title", text: "Grabación"
      assert_select '#home-folders-title, a[href="#home-folders-title"]', count: 0
      assert_select '.main-nav a[href=?]', browse_path(tipo: "music", carpeta: "Música")
      assert_select '#category-documentary-title', text: "The world up close"
      assert_empty profile.weekly_editions

      MediaItem.in_source(MediaSource.new).where(kind: "video").update_all(available: false)
      get catalog_home_path, headers: { "Accept-Language" => "en" }
      assert_select "#featured-title", text: "Álbum"
      assert_select "#home-feature-album", text: "Open album"

      MediaCollection.in_source(MediaSource.new).update_all(available: false)
      MediaItem.in_source(MediaSource.new).update_all(available: false)
      get catalog_home_path, headers: { "Accept-Language" => "en" }
      assert_select "#empty-library-title", text: "Your library is empty"
      assert_select ".empty-hero a[href=?]", library_path
    end
  end

  test "opens full categories, browse lists and search results in one page" do
    with_library do |root|
      38.times do |index|
        title = format("Título %02d", index + 1)
        file = add_file(root, "Películas/#{title} (1998).mp4")
        modified_at = Time.utc(2024, 1, 1) - index.days
        File.utime(modified_at, modified_at, file)
      end
      add_file(root, "Cine Argentino/Faro (1972)/Faro.mp4")
      add_file(root, "Animes/Luna/S01E01.mp4")
      add_file(root, "Recitales/Grabación (1998).mp4")
      LibraryScan.new.call
      profile = Profile.create!(name: "Ana")
      post sign_in_path, params: { profile_id: profile.id }

      category_path = catalog_home_path(categoria: "1990")
      get catalog_home_path, headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select '[aria-labelledby="category-1990-title"]' do
        assert_select '.media-card', count: 12
        assert_select '.card-title', text: "Título 13", count: 0
        assert_select 'a#category-1990-all[href=?]', category_path, text: "Ver todo"
      end
      assert_select '[aria-labelledby="category-classics-title"] .subtle-link', count: 0

      get category_path
      assert_response :success
      assert_select 'h1', text: "Cine de 1990 a 1999"
      assert_select '.media-grid .media-poster', count: 38
      assert_select '.media-grid[data-remote-grid] .media-card[data-remote-focus]', count: 1
      assert_select '.media-grid .card-title', text: "Título 38"
      assert_select '.media-grid .card-title', text: /Faro|Luna|Grabación/, count: 0
      assert_select 'a.back-link[data-remote-return][href=?]', catalog_home_path(anchor: "category-1990-all"), text: "Inicio"
      assert_select ".pagination", count: 0

      get catalog_home_path(categoria: "musica")
      assert_response :not_found

      get catalog_home_path(categoria: HomeCatalog::ALL_KEY, pagina: 2)
      assert_select ".page-heading p", text: "42 entradas"
      assert_select ".media-grid .media-card", count: 42
      assert_select ".media-grid .media-card img[loading=lazy]", count: 40
      assert_select ".media-grid .media-card.media-video img", count: 0
      assert_select 'a.back-link[href=?]', catalog_home_path
      assert_select ".pagination", count: 0

      get catalog_search_path
      assert_response :success
      assert_select "main .media-card", count: 0
      assert_select ".catalog-filter-row #catalog-search", count: 1

      MediaItem.in_source(MediaSource.new).where(kind: "movie", category: "Películas").update_all(genres: ["Drama"])
      get browse_path(tipo: "movies", categoria: "Drama", pagina: 2)
      assert_select ".media-grid .media-movie", count: 38
      assert_select ".media-grid .card-title", text: "Faro", count: 0
      assert_select ".pagination", count: 0

      get catalog_search_path(q: "Título")
      assert_select ".media-grid .media-card", count: 38
      assert_select ".media-grid .media-card[data-remote-focus]", count: 1
      assert_select ".pagination", count: 0

      movies = MediaItem.in_source(MediaSource.new).where(category: "Películas").order(:title)
      listened_at = Time.utc(2026, 1, 10, 12)
      activity = movies.ids.each_with_index.map { |id, index| { media_item_id: id, played_at: listened_at + index } }
      profile.media_activities.insert_all!(activity)
      get history_path(pagina: 2)
      assert_select ".history-list li", count: 38
      assert_select ".history-list li:first-child .history-title strong", text: "Título 38"
      assert_select ".history-list li:last-child .history-title strong", text: "Título 01"
      assert_select ".pagination", count: 0
    end
  end

  test "uses an indexed series as the feature when there are no movies" do
    with_library do |root|
      add_file(root, "Series/Órbita/S01E01.mp4")
      add_file(root, "Series/S01E05.mp4")
      LibraryScan.new.call
      series = MediaCollection.in_source(MediaSource.new).sole
      profile = Profile.create!(name: "Ana")
      post sign_in_path, params: { profile_id: profile.id }

      get catalog_home_path
      assert_response :success
      assert_select ".hero", count: 0
      assert_select ".media-series[href=?]", media_collection_path(series)
      assert_select '[aria-labelledby="category-series-title"] .media-episode', count: 1
      assert_select ".weekly-catalog", count: 0
    end
  end

  class UnavailableQueue < ActiveJob::QueueAdapters::TestAdapter
    def enqueue(_job)
      raise SolidQueue::Job::EnqueueError, "queue unavailable"
    end
  end

  test "home does not enqueue editorial recommendations if the queue is unavailable" do
    with_library(model: "test-model") do |root|
      add_file(root, "Películas/Faro (1972).mp4")
      LibraryScan.new.call
      profile = Profile.create!(name: "Ana")
      post sign_in_path, params: { profile_id: profile.id }

      adapter = GenerateWeeklyEditionJob.queue_adapter
      GenerateWeeklyEditionJob.queue_adapter = UnavailableQueue.new
      get catalog_home_path, headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".weekly-catalog", count: 0
      assert_not profile.weekly_editions.exists?
    ensure
      GenerateWeeklyEditionJob.queue_adapter = adapter if adapter
    end
  end

  test "preview shelves keep their ordering and link to the complete category" do
    with_library do |root|
      120.times do |index|
        add_file(root, format("Música/Tema %03d.flac", index + 1))
      end
      24.times do |index|
        album = format("Música/Artista/Álbum %02d", index + 1)
        add_file(root, "#{album}/01 Pista.flac")
        add_file(root, "#{album}/album.nfo", "<album><year>1972</year></album>")
      end
      LibraryScan.new.call
      profile = Profile.create!(name: "Preview")
      post sign_in_path, params: { profile_id: profile.id }

      instantiated = 0
      counter = lambda do |*args|
        payload = args.last
        instantiated += payload.fetch(:record_count) if %w[MediaItem MediaCollection].include?(payload[:class_name])
      end
      ActiveSupport::Notifications.subscribed(counter, "instantiation.active_record") do
        get catalog_home_path, headers: { "Accept-Language" => "es" }
      end
      assert_response :success
      assert_operator instantiated, :<=, 20, "Inicio materializó #{instantiated} objetos de catálogo para un avance de doce"
      expected_preview = (1..12).map { |index| format("Álbum %02d", index) }
      assert_equal expected_preview, css_select('[aria-labelledby="category-vintage_albums-title"] .card-title').map(&:text)
      folder_key = HomeCatalog.folder_key("Música")
      assert_select %([aria-labelledby="category-#{folder_key}-title"]), count: 0
      assert_select 'a#category-vintage_albums-all', count: 1

      get catalog_home_path(categoria: "vintage_albums")
      assert_response :success
      assert_equal (1..24).map { |index| format("Álbum %02d", index) },
        css_select(".media-grid .card-title").map(&:text)

      get catalog_home_path(categoria: folder_key)
      assert_response :success
      assert_select ".media-grid .media-card", count: 144
    end
  end

  test "editorial previews and full categories use the effective catalogue classification" do
    with_library do |root|
      13.times do |index|
        file = add_file(root, "Películas/Importada #{index + 1}.mp4")
        File.utime(Time.utc(2026, 1, 1) - index.days, Time.utc(2026, 1, 1) - index.days, file)
      end
      add_file(root, "Películas/NFO.mp4")
      add_file(root, "Películas/Corregida.mp4")
      add_file(root, "Películas/Retirada.mp4")
      add_file(root, "Series/Órbita/S01E01.mp4")
      add_file(root, "Documentales/Conversación.mp4")
      source = MediaSource.new
      LibraryScan.new(source).call
      items = MediaItem.in_source(source)
      imported = items.where("title LIKE 'Importada %'").order(file_modified_at: :desc).to_a
      imported.each do |entry|
        entry.record_catalog_metadata("imdb", { "genres" => ["Drama"], "match_identity" => entry.imdb_match_identity })
      end
      items.find_by!(title: "NFO").update!(nfo_metadata: { "genres" => ["Drama"], "countries" => ["Argentina"] })
      corrected = items.find_by!(title: "Corregida")
      corrected.update!(genres: ["Drama"])
      corrected.store_manual_metadata!("genres" => ["Comedy"])
      items.find_by!(title: "Retirada").update!(available: false, genres: ["Drama"])
      series = MediaCollection.in_source(source).find_by!(title: "Órbita")
      series.update!(nfo_metadata: { "genres" => ["Drama"] })
      series.available_items.first.record_catalog_metadata("imdb", { "genres" => ["Science Fiction"], "match_identity" => series.available_items.first.imdb_match_identity })
      video = items.find_by!(title: "Conversación")
      video.record_catalog_metadata("wikidata", { "genres" => ["Comedy"] })
      foreign = MediaItem.in_source(MediaSource.new(location: "foreign-volume")).create!(
        title: "Ajena", relative_path: "Películas/Ajena.mp4", kind: "movie", category: "Películas",
        search_text: "ajena", genres: ["Drama"], byte_size: 1, scan_token: "test", file_modified_at: Time.current)
      profile = Profile.create!(name: "Editorial")
      post sign_in_path, params: { profile_id: profile.id }

      get catalog_home_path, headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select '[aria-labelledby="category-drama-title"] .card-title', count: 12
      assert_select 'a#category-drama-all[href=?]', catalog_home_path(categoria: "drama")
      assert_select '[aria-labelledby="category-argentine_cinema-title"] .card-title', text: "NFO"
      assert_select '[aria-labelledby="category-comedy-title"] .card-title', text: "Corregida"
      assert_select '[aria-labelledby="category-comedy-title"] .card-title', text: "Conversación"
      assert_select '[aria-labelledby="category-sci_fi_fantasy-title"] .card-title', text: "Órbita"
      get catalog_home_path(categoria: "drama")
      assert_response :success
      assert_equal ["NFO", *imported.map(&:title), "Órbita"], css_select(".media-grid .card-title").map(&:text)
      assert_select ".media-grid .card-title", text: /Corregida|Retirada|Ajena/, count: 0
      assert foreign.available?
      series.store_manual_metadata!("genres" => [])
      items.find_by!(title: "NFO").store_manual_metadata!("countries" => [])
      get catalog_home_path
      assert_select '[aria-labelledby="category-argentine_cinema-title"] .card-title', count: 0
      assert_select '[aria-labelledby="category-sci_fi_fantasy-title"] .card-title', count: 0
      get catalog_home_path(categoria: "drama")
      assert_select ".media-grid .card-title", text: "Órbita", count: 0
    end
  end

  private

  def with_library(model: "")
    previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    previous_model = ENV["MELOTRON_OLLAMA_MODEL"]
    Dir.mktmpdir("melotron-home") do |root|
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      ENV["MELOTRON_OLLAMA_MODEL"] = model
      yield Pathname.new(root)
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = previous_source
    ENV["MELOTRON_OLLAMA_MODEL"] = previous_model
  end

  def add_file(root, relative_path, content = "indexed media")
    file = root.join(relative_path)
    file.dirname.mkpath
    file.write(content)
    file
  end
end
