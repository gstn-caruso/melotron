require "test_helper"
require "tmpdir"

class FavoritesTest < ActionDispatch::IntegrationTest
  test "saved favorites are available in the dedicated page and category playback remains intact" do
    with_library do |items|
      profile = sign_in("Ana")
      first_episode = items.fetch("Episodio 1")
      last_episode = items.fetch("Episodio 2")
      series = first_episode.media_collection
      track = items.fetch("Tango")
      film = items.fetch("Amanecer")
      concert = items.fetch("En vivo")

      post favorite_media_path(film)
      post favorite_media_path(track), params: { favorite: true, tab: "music" }, as: :json
      assert_response :success
      assert_equal true, response.parsed_body.fetch("favorite")
      assert_includes response.parsed_body.fetch("section"), "Tango"
      post favorite_media_path(concert), params: { favorite: true }
      post favorite_collection_path(series), params: { favorite: true }
      assert_redirected_to media_collection_path(series)

      { "movies" => [film.title, film], "music" => [track.title, track],
        "series" => [series.title, first_episode], "concerts" => [concert.title, concert] }.each do |tab, (title, first)|
        get browse_path(tipo: tab)
        assert_response :success
        assert_select ".media-grid .favorite-button", count: 0
        assert_select "[data-browse-favorites], [data-browse-recommendations]", count: 0
        get favorites_path
        assert_select ".card-title", text: title, count: 1
        assert_select "form[action] button[aria-pressed=true]"
        assert_includes favorite_ids_for(profile, tab), first.id
      end

      get media_item_path(first_episode, reproducir: 1, lista: "series")
      assert_select "a[data-favorites-next][href=?]", media_item_path(last_episode, reproducir: 1, lista: "series")
      get media_item_path(last_episode, reproducir: 1, lista: "series")
      assert_select "a[data-favorites-next]", count: 0
      get media_item_path(track, reproducir: 1, lista: "music")
      assert_select "[data-album-player][data-favorites-playback]"
      assert_select "a[data-favorites-next]", count: 0

      profile.media_activities.find_by!(media_item: track).update!(position: 12, duration: 80, played_at: Time.current)
      2.times { post favorite_media_path(track), params: { favorite: false }, as: :json }
      assert_equal({ "favorite" => false }, response.parsed_body)
      assert_equal 12, profile.media_activities.find_by!(media_item: track).position
      get catalog_search_path(q: track.title)
      assert_select ".media-track[href=?] .card-title", media_item_path(track), text: track.title
      assert_select ".media-track .card-favorite-indicator", count: 0

      other = open_session
      other.post sign_in_path, params: { profile_id: Profile.create!(name: "Luna").id }
      other.get browse_path(tipo: "series")
      other.assert_select "[data-browse-favorites] .card-title", count: 0
      other.assert_select "main .card-favorite-indicator", count: 0
      other.get media_collection_path(series)
      other.assert_select "form[action=?] button[aria-pressed=false]", favorite_collection_path(series)
    end
  end

  test "streams replace the matching favorite controls with their own presentation and tab" do
    with_library do |items|
      profile = sign_in("Ana")
      track = items.fetch("Tango")
      headers = { "Accept" => Mime[:turbo_stream].to_s }

      get media_collection_path(track.media_collection)
      assert_select "form[data-favorite-form][data-favorite-style=track] button.album-control[aria-pressed=false]"
      assert_select "form[data-favorite-form][data-favorite-style=album] button.album-enqueue[aria-pressed=false]"

      post favorite_media_path(track), params: { favorite: true, tab: "music" }, headers: headers
      assert_response :success
      assert_equal Mime[:turbo_stream].to_s, response.media_type
      assert_select "turbo-stream[action=replace][method=morph][targets]", count: FavoritesHelper::BUTTON_STYLES.size
      assert_select "turbo-stream[targets=?] template input[name=favorite][value=false]",
        "[data-favorite-key='#{profile.id}-#{favorite_media_path(track).parameterize}'][data-favorite-style='track']"
      assert_select "turbo-stream[targets] template button.album-control[aria-pressed=true]", count: 1
      assert_select "turbo-stream[targets] template button.icon-button[aria-pressed=true]", count: 1
      assert_select "turbo-stream[target^=browse-favorites-#{profile.id}-music] template .card-title", text: "Tango"

      post favorite_media_path(track), params: { favorite: false }, headers: headers
      assert_response :success
      assert_select "turbo-stream[targets] template button[aria-pressed=false]", count: FavoritesHelper::BUTTON_STYLES.size
      assert_select "turbo-stream[target]", count: 0
      assert_not profile.media_activities.find_by!(media_item: track).favorite?

      post favorite_media_path(track), params: { favorite: true }
      assert_redirected_to media_item_path(track)
      assert profile.media_activities.find_by!(media_item: track).favorite?
    end
  end

  test "favorite cards preserve destinations artwork and controls for each catalog entry" do
    with_library do |items|
      sign_in("Ana")
      film = items.fetch("Amanecer")
      series = items.fetch("Episodio 1").media_collection
      album = items.fetch("Tango").media_collection
      first = MediaItem.in_source(MediaSource.new).find_by!(relative_path: "Recitales/En el teatro/01 Inicio.mp4")
      concert = ConcertCatalog.new(items: MediaItem.in_source(MediaSource.new)).find(first.id)

      cases = [
        [favorite_media_path(film), media_item_path(film), media_art_path(film, poster: 1)],
        [favorite_collection_path(series), media_collection_path(series), collection_art_path(series, poster: 1)],
        [favorite_collection_path(album), media_collection_path(album), collection_art_path(album)],
        [favorite_concert_path(concert.identity), browse_path(tipo: "concerts", recital: concert.identity), nil]
      ]
      cases.each { |form, _, _| post form, params: { favorite: true }, as: :json }
      get favorites_path
      assert_response :success
      cases.each do |form, destination, artwork|
        shell = css_select(".media-card-shell").find { |card| card.at_css("a.media-card")["href"] == destination }
        assert shell, "Missing card for #{destination}"
        if artwork
          assert_equal artwork, shell.at_css("a.media-card img")["src"]
        else
          assert_nil shell.at_css("a.media-card img")
          assert shell.at_css("a.media-card .card-fallback")
        end
        assert_equal form, shell.at_css("form")["action"]
        assert_equal "true", shell.at_css("form button")["aria-pressed"]
      end
    end
  end

  test "plays mixed favorites and expands a starred album in track order without duplicates" do
    with_library do |items|
      sign_in("Ana")
      film = items.fetch("Amanecer")
      first_track = items.fetch("Tango")
      last_track = items.fetch("Eco")

      post favorite_collection_path(first_track.media_collection), params: { favorite: true }
      post favorite_media_path(last_track), params: { favorite: true }
      post favorite_media_path(film), params: { favorite: true }

      get browse_path(tipo: "music")
      assert_select ".catalog-section .media-album[href=?] .card-image > .card-favorite-indicator", media_collection_path(first_track.media_collection) do
        assert_select "svg[width=14][height=14]", count: 1
      end

      get favorites_path
      chain = [film, first_track, last_track].map { |entry| media_item_path(entry, reproducir: 1, lista: 1) }
      assert_select "#play-favorites[href=?]", chain.first
      assert_select ".media-grid form[action=?] button[aria-pressed=true]", favorite_media_path(film)
      chain.each_with_index do |url, index|
        get url
        assert_response :success
        if (next_url = chain[index + 1])
          assert_select "a[data-favorites-next][href=?]", next_url
        else
          assert_select "a[data-favorites-next]", count: 0
        end
      end
    end
  end

  test "stars a full concert and plays its recordings in concert order" do
    with_library do
      sign_in("Ana")
      recordings = MediaItem.in_source(MediaSource.new).where("relative_path LIKE ?", "Recitales/En el teatro/%")
        .order(:relative_path).to_a
      first, last = recordings

      get browse_path(tipo: "concerts")
      assert_select ".concert-grid .favorite-button", count: 0
      group = ConcertCatalog.new(items: MediaItem.in_source(MediaSource.new)).find(first.id)
      get browse_path(tipo: "concerts", recital: first.id)
      assert_select ".detail-actions form[action=?] button[aria-pressed=false]", favorite_concert_path(group.identity)
      post favorite_concert_path(first), params: { favorite: true, tab: "concerts" }, as: :json
      assert_response :success
      assert_includes response.parsed_body.fetch("section"), "En el teatro"
      post favorite_media_path(last), params: { favorite: true }

      get browse_path(tipo: "concerts")
      assert_select ".concert-grid a[href=?] .card-image > .card-favorite-indicator", browse_path(tipo: "concerts", vista: "artist", recital: group.identity)
      assert_equal first.id, favorite_ids_for(Profile.find_by!(name: "Ana"), "concerts").first
      get media_item_path(first, reproducir: 1, lista: "concerts")
      assert_select "[data-favorites-next][href=?]", media_item_path(last, reproducir: 1, lista: "concerts")
      get media_item_path(last, reproducir: 1, lista: "concerts")
      assert_select "[data-favorites-next]", count: 0

      post favorite_concert_path(first), params: { favorite: false }, as: :json
      get browse_path(tipo: "concerts")
      assert_equal [last.id], favorite_ids_for(Profile.find_by!(name: "Ana"), "concerts")
    end
  end

  test "a saved recital survives removing and adding recordings without changing the detail URL" do
    with_library do
      profile = sign_in("Ana")
      source = MediaSource.new
      first, last = MediaItem.in_source(source).where("relative_path LIKE ?", "Recitales/En el teatro/%").order(:relative_path)

      post favorite_concert_path(first), params: { favorite: true }, as: :json
      assert_response :success
      get favorites_path
      detail = css_select(".media-grid a.media-card").sole["href"]
      assert_match(/\Aconcert-[0-9a-f]{64}\z/, profile.concert_favorites.sole.concert_key)

      File.delete(source.file(first.relative_path))
      LibraryScan.new(source).call
      get detail
      assert_response :success
      assert_select ".concert-recordings .track-link", count: 1
      assert_select ".concert-recordings a[href=?]", media_item_path(last, reproducir: 1, de_recital: 1, vista: "artist")
      get favorites_path
      assert_equal detail, css_select(".media-grid a.media-card").sole["href"]
      assert_select "#play-favorites[href=?]", media_item_path(last, reproducir: 1, lista: 1)

      earlier_path = "Recitales/En el teatro/00 Preludio.mp4"
      Pathname(source.root).join(earlier_path).write("media")
      LibraryScan.new(source).call
      earlier = MediaItem.in_source(source).find_by!(relative_path: earlier_path)
      get favorites_path
      assert_equal detail, css_select(".media-grid a.media-card").sole["href"]
      assert_select "#play-favorites[href=?]", media_item_path(earlier, reproducir: 1, lista: 1)
      get media_item_path(earlier, reproducir: 1, lista: "concerts")
      assert_select "[data-favorites-next][href=?]", media_item_path(last, reproducir: 1, lista: "concerts")

      post favorite_concert_path(last), params: { favorite: false }, as: :json
      assert_empty profile.concert_favorites.reload
    end
  end

  test "legacy recital favorite and numeric detail link resolve after the original recording disappears" do
    with_library do
      profile = sign_in("Ana")
      source = MediaSource.new
      first, last = MediaItem.in_source(source).where("relative_path LIKE ?", "Recitales/En el teatro/%").order(:relative_path)
      favorite = profile.concert_favorites.create!(media_item: first)
      assert_nil favorite.concert_key

      File.delete(source.file(first.relative_path))
      LibraryScan.new(source).call

      get browse_path(tipo: "concerts", recital: first.id)
      assert_response :success
      assert_select ".concert-recordings .track-link", count: 1
      group = ConcertCatalog.new(items: MediaItem.in_source(source)).find(first.id)
      assert_select "form[action=?] button[aria-pressed=true]", favorite_concert_path(group.identity)
      get favorites_path
      assert_select "#play-favorites[href=?]", media_item_path(last, reproducir: 1, lista: 1)

      post favorite_concert_path(group.identity), params: { favorite: false }, as: :json
      assert_response :success
      assert_empty profile.concert_favorites.reload
    end
  end

  test "favorite writes evict playlists for their profile across cache stores" do
    with_memory_caches do |writer_cache, reader_cache|
      with_library do |items|
        profile = sign_in("Ana")
        film = items.fetch("Amanecer")
        episode = items.fetch("Episodio 1")
        concert = MediaItem.in_source(MediaSource.new).find_by!(relative_path: "Recitales/En el teatro/01 Inicio.mp4")
        other_profile = Profile.create!(name: "Luna")
        other_playlist = ["favorites", other_profile.id, "playlist"]
        writer_cache.write(other_playlist, [film.id])

        [[favorite_media_path(film), "movies", film],
          [favorite_collection_path(episode.media_collection), "series", episode],
          [favorite_concert_path(concert), "concerts", concert]].each do |path, tab, first|
          Rails.cache = reader_cache
          assert_empty favorite_ids_for(profile, tab)
          assert_equal [true], favorite_cache_reads { favorite_ids_for(profile, tab) }

          Rails.cache = writer_cache
          favorite_ids_for(profile, tab)
          old_playlist = ["favorites", profile.id, "playlist"]
          writer_cache.write(old_playlist, [])
          post path, params: { favorite: "unknown" }, as: :json
          assert_response :unprocessable_content
          assert_equal [true], favorite_cache_reads { favorite_ids_for(profile, tab) }

          post path, params: { favorite: true }, as: :json
          assert_equal({ "favorite" => true }, response.parsed_body)
          assert_nil writer_cache.read(old_playlist)
          assert_equal [false], favorite_cache_reads { favorite_ids_for(profile, tab) }
          assert_equal first.id, favorite_ids_for(profile, tab).first

          Rails.cache = reader_cache
          assert_equal [false], favorite_cache_reads { favorite_ids_for(profile, tab) }
          assert_equal first.id, favorite_ids_for(profile, tab).first
        end

        assert_equal [film.id], writer_cache.read(other_playlist)
      end
    end
  end

  test "repeated explicit favorite states preserve the cache revision" do
    with_memory_caches do |cache, _|
      with_library do |items|
        profile = sign_in("Ana")
        film = items.fetch("Amanecer")
        episode = items.fetch("Episodio 1")
        concert = MediaItem.in_source(MediaSource.new).find_by!(relative_path: "Recitales/En el teatro/01 Inicio.mp4")

        [favorite_media_path(film), favorite_collection_path(episode.media_collection),
          favorite_concert_path(concert)].each do |path|
          revision = profile.reload.favorites_revision
          post path, params: { favorite: true }, as: :json
          assert_equal({ "favorite" => true }, response.parsed_body)
          assert_equal revision + 1, profile.reload.favorites_revision

          playlist = ["favorites", profile.id, "playlist"]
          cache.write(playlist, [film.id])
          post path, params: { favorite: true }, as: :json
          assert_equal revision + 1, profile.reload.favorites_revision
          assert_equal [film.id], cache.read(playlist)

          post path, params: { favorite: false }, as: :json
          assert_equal({ "favorite" => false }, response.parsed_body)
          assert_equal revision + 2, profile.reload.favorites_revision
          assert_nil cache.read(playlist)
          post path, params: { favorite: false }, as: :json
          assert_equal revision + 2, profile.reload.favorites_revision
        end
      end
    end
  end

  test "a reindex changes cached favorite playback in another cache store" do
    with_memory_caches do |web_cache, scanner_cache|
      with_library do |items|
        sign_in("Ana")
        first = items.fetch("Tango")
        last = items.fetch("Eco")
        post favorite_collection_path(first.media_collection), params: { favorite: true }
        get favorites_path
        assert_select "#play-favorites[href=?]", media_item_path(first, reproducir: 1, lista: 1)
        assert_equal [true], favorite_cache_reads { get favorites_path }

        Rails.cache = scanner_cache
        source = MediaSource.new
        File.delete(source.file(first.relative_path))
        LibraryScan.new(source).call

        Rails.cache = web_cache
        assert_equal [false], favorite_cache_reads { get favorites_path }
        assert_select "#play-favorites[href=?]", media_item_path(last, reproducir: 1, lista: 1)
      end
    end
  end

  private

  def favorite_ids_for(profile, tab)
    source = MediaSource.new
    FavoriteCatalog.new(profile: profile.reload, source: source,
      items: MediaItem.in_source(source), collections: MediaCollection.in_source(source)).playback_ids(tab)
  end

  def with_memory_caches
    original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    yield Rails.cache, ActiveSupport::Cache::MemoryStore.new
  ensure
    Rails.cache = original_cache
  end

  def favorite_cache_reads
    hits = []
    subscriber = ->(_name, _started, _finished, _id, payload) do
      hits << payload[:hit] if payload[:key].start_with?("favorites/")
    end
    ActiveSupport::Notifications.subscribed(subscriber, "cache_read.active_support") { yield }
    hits
  end

  def sign_in(name)
    Profile.create!(name: name).tap do |profile|
      post sign_in_path, params: { profile_id: profile.id }
      assert_redirected_to catalog_home_path
    end
  end

  def with_library
    Dir.mktmpdir do |root|
      previous = ENV["MELOTRON_MEDIA_SOURCE"]
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      files = ["Películas/Amanecer.mp4", "Series/Órbita/S01E01.mp4", "Series/Órbita/S01E02.mp4",
        "Recitales/En vivo.mp4", "Recitales/En el teatro/01 Inicio.mp4", "Recitales/En el teatro/02 Cierre.mp4",
        "Música/Artista/Luz/01 Tango.flac", "Música/Artista/Luz/02 Eco.flac"]
      files.each do |relative_path|
        path = Pathname(root).join(relative_path)
        path.dirname.mkpath
        path.write("indexed media")
      end
      source = MediaSource.new
      LibraryScan.new(source).call
      yield MediaItem.in_source(source).index_by(&:title)
    ensure
      ENV["MELOTRON_MEDIA_SOURCE"] = previous
    end
  end
end
