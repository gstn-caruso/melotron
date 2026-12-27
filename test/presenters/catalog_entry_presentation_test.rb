require "test_helper"

class CatalogEntryPresentationTest < ActiveSupport::TestCase
  test "presenters use the preloaded favorite snapshot with no database reads" do
    profile = Profile.create!(name: "Ana")
    film = item("Faro.mp4", "movie", "Películas")
    other_film = item("Bruma.mp4", "movie", "Películas")
    album = MediaCollection.create!(source_key: "presentation", relative_path: "Música/Álbum",
      kind: "album", category: "Música", title: "Álbum", search_text: "album", scan_token: "test")
    recording = item("Recitales/En vivo/01 Apertura.mp4", "video", "Recitales")
    item("Recitales/En vivo/02 Cierre.mp4", "video", "Recitales")
    concert = ConcertCatalog.new(items: MediaItem.where(source_key: "presentation", available: true)).find(recording.id)
    favorites = ProfileFavorites.new(profile)
    favorites.set_item(film, favorite: true)
    favorites.set_collection(album, favorite: true)
    favorites.set_concert(concert, favorite: true)
    selection = ProfileFavoriteSelection.load(profile)
    routes = Rails.application.routes.url_helpers

    queries = []
    subscriber = ->(*args) { queries << args.last.fetch(:sql) }
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
      film_card = CatalogEntryPresentation.for(film, routes: routes, favorites: selection)
      other_card = CatalogEntryPresentation.for(other_film, routes: routes, favorites: selection)
      album_card = CatalogEntryPresentation.for(album, routes: routes, favorites: selection)
      concert_card = CatalogEntryPresentation.for(concert, routes: routes, favorites: selection)

      assert film_card.favorite?
      assert_not other_card.favorite?
      assert album_card.favorite?
      assert concert_card.favorite?
      assert_equal routes.media_item_path(film), film_card.url
      assert_equal routes.media_art_path(film, poster: 1), film_card.poster_url
      assert_equal routes.collection_art_path(album), album_card.artwork_url
      assert_equal routes.favorite_collection_path(album), album_card.favorite_path
      assert_equal routes.browse_path(tipo: "concerts", recital: concert.identity), concert_card.url
      assert_equal routes.favorite_concert_path(concert.identity), concert_card.favorite_path
      assert_equal :film, film_card.icon
      assert_equal :music, album_card.icon
      assert_equal :right, concert_card.action_icon
    end
    assert_empty queries
  end

  private

  def item(path, kind, category)
    MediaItem.create!(source_key: "presentation", relative_path: path, kind: kind, category: category,
      title: File.basename(path, ".*"), search_text: path, scan_token: "test", byte_size: 1,
      file_modified_at: Time.current)
  end
end
