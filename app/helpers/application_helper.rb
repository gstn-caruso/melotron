module ApplicationHelper
  ICONS = {
    logo: '<circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="2"/><path d="M5.8 13.8a6.5 6.5 0 0 1 8-8m4.4 4.4a6.5 6.5 0 0 1-8 8"/>',
    home: '<path d="m3 10 9-7 9 7v10a1 1 0 0 1-1 1h-5v-7H9v7H4a1 1 0 0 1-1-1z"/>',
    grid: '<rect x="3.5" y="3.5" width="7" height="7" rx="1"/><rect x="13.5" y="3.5" width="7" height="7" rx="1"/><rect x="3.5" y="13.5" width="7" height="7" rx="1"/><rect x="13.5" y="13.5" width="7" height="7" rx="1"/>',
    film: '<rect x="3" y="3" width="18" height="18" rx="2"/><path d="M7 3v18M17 3v18M3 9h4m-4 6h4m10-6h4m-4 6h4M7 12h10"/>',
    tv: '<rect x="3" y="7" width="18" height="13" rx="2"/><path d="m8 3 4 4 4-4"/>',
    music: '<path d="M9 18V5l11-2v13"/><ellipse cx="6" cy="18" rx="3" ry="2"/><ellipse cx="17" cy="16" rx="3" ry="2"/>',
    videos: '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="m10 9 5 3-5 3z"/>',
    heart: '<path d="M20.8 8.6c0 4.3-8.8 9.7-8.8 9.7S3.2 12.9 3.2 8.6A4.4 4.4 0 0 1 12 7.8a4.4 4.4 0 0 1 8.8.8Z"/>',
    star: '<path d="m12 3 2.8 5.7 6.2.9-4.5 4.4 1 6.2-5.5-2.9-5.5 2.9 1-6.2L3 9.6l6.2-.9z"/>',
    history: '<path d="M3 11a9 9 0 1 1 2.6 7.4M3 6v5h5m4-4v5l3 2"/>',
    server: '<rect x="3" y="4" width="18" height="7" rx="2"/><rect x="3" y="13" width="18" height="7" rx="2"/><path d="M7 7.5h.01M7 16.5h.01m4-9h6m-6 9h6"/>',
    search: '<circle cx="10.8" cy="10.8" r="6.3"/><path d="m16 16 4.4 4.4"/>',
    left: '<path d="m15 18-6-6 6-6"/>',
    right: '<path d="m9 18 6-6-6-6"/>',
    down: '<path d="m6 9 6 6 6-6"/>',
    plus: '<path d="M12 5v14M5 12h14"/>',
    grip: '<path d="M8 6h8M8 12h8M8 18h8"/>',
    arrow: '<path d="M5 12h14m-6-6 6 6-6 6"/>',
    play: '<path d="M7 4.8 20 12 7 19.2z" fill="currentColor" stroke-linejoin="round"/>',
    pause: '<path d="M9 5v14m6-14v14" stroke-width="3.5"/>',
    stop: '<rect x="5" y="5" width="14" height="14" rx="1.5" fill="currentColor"/>',
    rewind: '<path d="M7 4v5H2m1.7-.1a9 9 0 1 1-.4 7"/>',
    forward: '<path d="M17 4v5h5m-1.7-.1a9 9 0 1 0 .4 7"/>',
    previous: '<path d="M5 5v14m14-14L8 12l11 7z" fill="currentColor"/>',
    next: '<path d="M19 5v14M5 5l11 7-11 7z" fill="currentColor"/>',
    shuffle: '<path d="M4 6h2c5 0 7 12 12 12h2m-3-3 3 3-3 3M4 18h2c2 0 3.3-2 4.4-4.4M14 8.8C15.2 7.2 16.4 6 18 6h2m-3-3 3 3-3 3"/>',
    repeat: '<path d="M4 12V7h15m-3-3 3 3-3 3m4 2v5H5m3-3-3 3 3 3"/>',
    repeat_one: '<path d="M4 12V7h15m-3-3 3 3-3 3m4 2v5H5m3-3-3 3 3 3m3-10 1.5-1v6"/>',
    subtitles: '<rect x="3" y="5" width="18" height="14" rx="3"/><path d="M7 11h4m3 0h3M7 15h2m3 0h5"/>',
    episodes: '<rect x="3" y="8" width="15" height="12" rx="2"/><path d="M7 4h12a3 3 0 0 1 3 3v9"/>',
    speed: '<path d="M4.2 18a9 9 0 1 1 15.6 0zM12 15l4-5M6.5 12h.1M12 8h.1"/>',
    queue: '<path d="M4 6h16M4 11h16M4 16h8m4-1 4 2.5-4 2.5z"/>',
    clock: '<circle cx="12" cy="12" r="8.4"/><path d="M12 7v5l3 2"/>',
    close: '<path d="m6 6 12 12M6 18 18 6"/>',
    expand: '<path d="M9 4H4v5m11-5h5v5m0 6v5h-5m-6 0H4v-5"/>',
    collapse: '<path d="M4 9h5V4m11 5h-5V4m5 11h-5v5M4 15h5v5"/>',
    check: '<path d="m5 12 4 4L19 6"/>',
    info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v5m0-8h.01"/>',
    offline: '<path d="M3 9a15 15 0 0 1 18 0m-15 4a10 10 0 0 1 12 0m-9 4a5 5 0 0 1 6 0m-3 4h.01"/>',
    refresh: '<path d="M20 11a8 8 0 1 0-2 6m2-11v5h-5"/>',
    external: '<path d="M13 5h6v6m0-6-8 8m7 1v4a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h4"/>',
    install: '<path d="M12 3v12m-4-4 4 4 4-4M5 16v4h14v-4"/>',
    user: '<circle cx="12" cy="8" r="3.2"/><path d="M5 21v-2a5 5 0 0 1 5-5h4a5 5 0 0 1 5 5v2"/>',
    logout: '<path d="M11 4H5v16h6m3-12 4 4-4 4m-5-4h11"/>'
  }.freeze
  FOLDER_TABS = { "peliculas" => "movies", "series" => "series", "musica" => "music", "recitales" => "concerts" }.freeze

  def icon(name, size: 22)
    content_tag(:svg, ICONS.fetch(name).html_safe, width: size, height: size, viewBox: "0 0 24 24",
      fill: "none", stroke: "currentColor", "stroke-width": 1.65, "stroke-linecap": "round",
      "stroke-linejoin": "round", "aria-hidden": "true")
  end

  def brand
    destination = current_profile && !profile_entry? ? catalog_home_path : root_path
    link_to(destination, class: "brand", aria: { label: t("ui.brand_label") }) do
      safe_join([content_tag(:span, icon(:logo, size: 25), class: "brand-mark"), content_tag(:span, "melotron", class: "brand-word")])
    end
  end

  def profile_entry?
    %w[sessions registrations].include?(controller_name)
  end

  def active_catalog_section
    return "search" if @query.present?

    folder = @folder || @item&.category || @collection&.category || @concert&.first_video&.category
    folder ||= @category if @tab == "concerts"
    folder ||= @home_category&.title if @home_category&.key.to_s.start_with?("carpeta-")
    folder ||= library_folders.find { |name| folder_tab(name) == @tab } if @tab.in?(FOLDER_TABS.values)
    return HomeCatalog.folder_key(folder) if library_folders.include?(folder)

    "browse" if folder || @tab == "browse" || (controller_name == "catalog" && action_name == "browse")
  end

  def folder_tab(name)
    FOLDER_TABS[MediaText.normalize(name)]
  end

  def navigation_link(section, label, url, active_section, symbol: nil)
    content = symbol ? icon(symbol, size: 24) : label
    link_to content, url, id: "nav-#{section}", class: "nav-link", title: (label if symbol),
      aria: { label: (label if symbol), current: ("page" if section == active_section) }
  end

  def avatar_for(profile)
    key = profile.avatar_key
    emoji, color = Profile::AVATARS.fetch(key)
    tag.span(emoji, class: "avatar", style: "--avatar-color: #{color}", role: "img", aria: { label: t("avatars.#{key}") })
  end

  def profile_accent_style(profile)
    return unless profile

    color = profile.effective_accent_color
    red, green, blue = color.delete_prefix("#").scan(/../).map do |hex|
      channel = hex.to_i(16) / 255.0
      channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055)**2.4
    end
    luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
    foreground = luminance < 0.179 ? "#fff" : "#000"

    text_color = color
    minimum_text_luminance = 0.28
    if luminance < minimum_text_luminance
      # Linear sRGB lets the white mix reach the target luminance directly.
      white_mix = (100 * (minimum_text_luminance - luminance) / (1 - luminance)).round(2)
      text_color = "color-mix(in srgb-linear, #{color}, white #{white_mix}%)"
    end

    "--accent: #{color}; --on-accent: #{foreground}; --accent-text: #{text_color}"
  end

  def artwork_url(entry, backdrop: false)
    options = backdrop ? { fondo: 1 } : {}
    entry.is_a?(MediaCollection) ? collection_art_path(entry, **options) : media_art_path(entry, **options)
  end

  def poster_url(entry)
    entry.kind == "series" ? collection_art_path(entry, poster: 1) : media_art_path(entry, poster: 1)
  end

  def entry_url(entry, **options)
    entry.is_a?(MediaCollection) ? media_collection_path(entry, **options) : media_item_path(entry, **options)
  end

  def entry_favorite?(entry)
    case entry
    when ConcertCatalog::Concert
      @favorite_concert_ids ||= current_profile.concert_favorites.pluck(:media_item_id).to_set
      entry.video_ids.any? { |id| @favorite_concert_ids.include?(id) }
    when MediaCollection
      @favorite_collection_ids ||= current_profile.collection_favorites.pluck(:media_collection_id).to_set
      @favorite_collection_ids.include?(entry.id)
    else
      @favorite_item_ids ||= current_profile.media_activities.where(favorite: true).pluck(:media_item_id).to_set
      @favorite_item_ids.include?(entry.id)
    end
  end

  def entry_favorite_path(entry)
    case entry
    when ConcertCatalog::Concert then favorite_concert_path(entry.first_video)
    when MediaCollection then favorite_collection_path(entry)
    else favorite_media_path(entry)
    end
  end

  def favorites_playback_path(item, tab: nil, folder: nil)
    media_item_path(item, reproducir: 1, lista: tab || 1, carpeta: folder)
  end

  def catalog_score(score, order)
    value = number_with_precision(score, precision: 1, strip_insignificant_zeros: true)
    t("catalog.score.#{order}", value: value)
  end

  def entry_icon(entry)
    case entry.kind
    when "movie" then :film
    when "episode", "series" then :tv
    when "album", "track" then :music
    else :videos
    end
  end

  def entry_meta(entry)
    details = case entry.kind
    when "track", "album" then [entry.artist.presence || entry.category, entry.year]
    when "episode" then [entry.media_collection&.title || entry.category, ("T#{entry.season} · E#{entry.episode}" if entry.season && entry.episode)]
    else [entry.category, entry.year]
    end
    details.compact.join(" · ")
  end

  def poster_meta(entry)
    genres = entry.catalog_genres.flat_map { |genre| genre.split(/[\/|;,]/) }
      .filter_map { |genre| genre.squish.presence }
      .uniq { |genre| MediaText.normalize(genre) }
    [entry.year, *genres.first(2)].compact.join(" · ")
  end

  def music_artist_link(name, fallback: nil, **options)
    credit = ArtistCredit.new(name)
    return fallback unless credit.key

    link_to credit.display_name, music_artist_path(nombre: credit.key), class: "music-artist-link", **options
  end

  def release_decade(year)
    year ? "#{year}–#{year + 9}" : t("catalog.unknown_year")
  end

  def entry_description(entry)
    return entry.film_synopsis if entry.kind == "movie"

    { "text" => entry.description } if entry.description.present?
  end

  def audio_track_data(track, artist:, entry:)
    { audio_track: true, title: track.title, artist: artist, progress_url: media_activity_path(track),
      resume: (entry.position if entry && !entry.completed?), details_url: media_item_path(track),
      stream_url: media_stream_path(track), playback_url: media_playback_path(track), filename: File.basename(track.relative_path) }
  end

  def audio_release_data(entry)
    album = entry.is_a?(MediaCollection) ? entry : entry.media_collection
    { release_id: album ? "album-#{album.id}" : "track-#{entry.id}",
      release_title: album&.title, release_cover: artwork_url(album || entry) }
  end

  def playback_time(seconds)
    hours, remainder = seconds.to_i.divmod(3600)
    minutes, seconds = remainder.divmod(60)
    hours.positive? ? format("%d:%02d:%02d", hours, minutes, seconds) : format("%d:%02d", minutes, seconds)
  end

  def description_preview(text, length: 180)
    text.squish.truncate(length, separator: " ", omission: "…")
  end

  def wikipedia_article_url(synopsis)
    title = URI.encode_www_form_component(synopsis.fetch("article").tr(" ", "_"))
    "https://#{synopsis.fetch('language')}.wikipedia.org/wiki/#{title}"
  end

  def section_count(count)
    number_with_delimiter(count)
  end

  def activity_date(timestamp, include_time: false)
    return unless timestamp

    format = t("catalog.date_format")
    format += " · %H:%M" if include_time
    time_tag(timestamp, timestamp.getlocal.strftime(format))
  end

  def letterboxd_film_url(item, imdb_id)
    return "https://letterboxd.com/tmdb/#{item.tmdb_id}/" if item.tmdb_id&.positive?
    return "https://letterboxd.com/imdb/#{imdb_id}/" if ImdbItems::ID.match?(imdb_id.to_s)

    "https://letterboxd.com/search/films/#{ERB::Util.url_encode(film_lookup(item))}/"
  end

  def imdb_title_url(item, imdb_id, reviews: false)
    if ImdbItems::ID.match?(imdb_id.to_s)
      return "https://www.imdb.com/title/#{imdb_id}/#{'reviews/' if reviews}"
    end

    "https://www.imdb.com/find/?#{URI.encode_www_form(q: film_lookup(item), s: "tt")}"
  end

  def rotten_tomatoes_search_url(item)
    "https://www.rottentomatoes.com/search?#{URI.encode_www_form(search: film_lookup(item))}"
  end

  def film_lookup(item)
    [item.original_title.presence || item.title, item.year].compact.join(" ")
  end
end
