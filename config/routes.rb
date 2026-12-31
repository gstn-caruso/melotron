Rails.application.routes.draw do
  root "sessions#new"
  get "stremio", to: "stremio#index", as: :stremio
  get "stremio/:addon/:type/:imdb", to: "stremio#show", as: :stremio_title, constraints: { addon: /[1-9]\d{0,18}/, type: /movie|series/, imdb: /tt\d{7,12}/ }
  get "tv", to: "television#show", as: :tv
  get "inicio", to: "catalog#index", as: :catalog_home
  get "explorar", to: "catalog#legacy_browse", as: :legacy_browse
  direct :browse do |options|
    if options[:host] || url_options[:host]
      route_for(:catalog_home, options)
    else
      catalog_home_path(options)
    end
  end
  get "buscar", to: "catalog#search", as: :catalog_search
  get "artista", to: "catalog#artist", as: :music_artist
  get "persona/:provider/:id/retrato", to: "catalog#person_portrait", as: :catalog_person_portrait
  get "persona/:provider/:id", to: "catalog#person", as: :catalog_person
  get "series/:slug", to: "catalog#collection", as: :series, constraints: { slug: SeriesSlug::SEGMENT }
  get "albums/:id", to: "catalog#album", as: :album, constraints: { id: /[1-9]\d{0,18}/ }
  get "coleccion/:id", to: "catalog#collection", as: :legacy_media_collection
  direct :media_collection do |collection, options|
    if collection.is_a?(CatalogGroup) && collection.has_attribute?(:series_slug) && collection.series_slug.present? && collection.kind == "series"
      route, identifier = :series, collection.series_slug
    elsif collection.is_a?(CatalogGroup) && collection.has_attribute?(:kind) && collection.kind == "album"
      route, identifier = :album, collection
    else
      route, identifier = :legacy_media_collection, collection
    end
    if options[:host] || url_options[:host]
      route_for(route, identifier, options)
    else
      public_send("#{route}_path", identifier, options)
    end
  end
  get "coleccion/:id/editar", to: "manual_metadata#edit", defaults: { entry_type: "collection" }, as: :edit_collection_metadata
  patch "coleccion/:id/editar", to: "manual_metadata#update", defaults: { entry_type: "collection" }
  get "coleccion/:id/portada", to: "media#collection_art", as: :collection_art
  get "diseno-tapa/:id/portada", to: "catalog_work_design_covers#show", as: :catalog_work_design_cover
  resources :music_playlists, path: "listas-musicales" do
    collection { post :import, path: "importar" }
    member do
      get :cover, path: "portada"
      get :export, path: "exportar"
    end
    resources :entries, controller: "music_playlist_entries", path: "pistas", only: [:create, :update, :destroy]
  end

  resources :catalog_sagas, path: "sagas", only: %i[index show edit update] do
    member { post :regenerate, path: "regenerar" }
  end
  get "mi-lista", to: "catalog#favorites", as: :favorites
  get "historial", to: "catalog#history", as: :history
  get "peliculas/:slug", to: "media#show", as: :movie, constraints: { slug: MovieSlug::SEGMENT }
  get "titulo/:id", to: "media#show", as: :legacy_media_item
  direct :media_item do |item, options|
    if item.is_a?(MediaItem) && item.has_attribute?(:movie_slug) && item.movie_slug.present? && item.kind == "movie"
      route, identifier = :movie, item.movie_slug
    else
      route, identifier = :legacy_media_item, item
    end
    # A context-free path helper (e.g. a presenter using url_helpers) has
    # no request host; do not force one to construct a relative link.
    if options[:host] || url_options[:host]
      route_for(route, identifier, options)
    else
      public_send("#{route}_path", identifier, options)
    end
  end
  get "titulo/:id/editar", to: "manual_metadata#edit", defaults: { entry_type: "item" }, as: :edit_item_metadata
  patch "titulo/:id/editar", to: "manual_metadata#update", defaults: { entry_type: "item" }
  get "titulo/:id/portada", to: "media#art", as: :media_art
  get "titulo/:id/stream", to: "media#stream", as: :media_stream
  get "titulo/:id/reproduccion", to: "media#playback", as: :media_playback
  get "titulo/:id/compatible/:variant", to: "media#adapted_stream", as: :media_adapted_stream
  get "titulo/:id/subtitulo/:track", to: "media#subtitle", as: :media_subtitle
  patch "titulo/:id/subtitulos", to: "media#subtitle_preference", as: :media_subtitle_preference
  post "titulo/:id/preparar", to: "media#prepare", as: :prepare_media
  get "titulo/:id/estado", to: "media#status", as: :media_status
  post "titulo/:id/actividad", to: "media#activity", as: :media_activity
  patch "titulo/:id/preferencia", to: "movie_preferences#update", as: :movie_preference
  patch "titulo/:id/estado-visto", to: "watch_activities#update", as: :media_watch_activity
  post "titulo/:id/favorito", to: "favorites#item", as: :favorite_media
  post "coleccion/:id/favorito", to: "favorites#collection", as: :favorite_collection
  post "recital/:id/favorito", to: "favorites#concert", as: :favorite_concert

  scope "comunidad/:tipo/:id", constraints: { tipo: /titulo|serie/ } do
    post "comentarios", to: "media_discussions#create", as: :media_discussion_comments
    delete "comentarios/:comment_id", to: "media_discussions#destroy", as: :media_discussion_comment
  end

  get "administracion", to: "administration#show", as: :administration
  get "administracion/stremio", to: "administration_stremio#index", as: :administration_stremio
  post "administracion/stremio", to: "administration_stremio#create"
  patch "administracion/stremio/:id", to: "administration_stremio#update", as: :administration_stremio_addon
  get "administracion/tv", to: "administration_television#index", as: :administration_tv
  post "administracion/tv", to: "administration_television#create"
  post "administracion/tv/investigacion", to: "administration_television#research", as: :administration_tv_research
  patch "administracion/tv/candidatos/:id/revisado", to: "administration_television#review_candidate", as: :review_administration_tv_candidate
  patch "administracion/tv/candidatos/:id/descartar", to: "administration_television#dismiss_candidate", as: :dismiss_administration_tv_candidate
  patch "administracion/tv/:id", to: "administration_television#update", as: :administration_tv_channel
  get "administracion/rendimiento", to: "administration#performance", as: :administration_performance
  get "administracion/metricas", to: "administration#metrics", as: :administration_metrics
  post "administracion/auditoria", to: "administration#audit", as: :audit_library

  get "recomendaciones", to: "music_recommendations#show", as: :music_recommendations
  get "biblioteca", to: "library#show", as: :library
  post "biblioteca/actualizar", to: "library#scan", as: :scan_library
  get "ingresar", to: "sessions#new", as: :sign_in
  post "ingresar", to: "sessions#create"
  post "salir", to: "sessions#destroy", as: :sign_out
  get "registrarse", to: "registrations#new", as: :sign_up
  post "registrarse", to: "registrations#create"
  resources :profiles, path: "perfiles", only: [:index] do
    collection do
      get "ocultas", action: :hidden_movies, as: :hidden_movies
      get "estadisticas", action: :statistics, as: :statistics
      post :lastfm
      patch :lastfm_credentials
      patch :avatar
      patch :accent
      patch :password
      post :letterboxd
      post :letterboxd_csv
      post :authorize_letterboxd
      get :letterboxd_callback
      post :imdb_csv
      post :disconnect
      get "integraciones/:provider", action: :integration, as: :integration
      post :authorize_lastfm
      get :lastfm_callback
    end
  end

  get "manifest.webmanifest", to: "pwa#manifest", as: :pwa_manifest
  get "service-worker.js", to: "pwa#service_worker", as: :pwa_service_worker
  get "sin-conexion", to: "pwa#offline"
  get "up", to: "rails/health#show", as: :rails_health_check
end
