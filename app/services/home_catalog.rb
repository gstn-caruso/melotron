require "digest"

class HomeCatalog
  SHELF_SIZE = 12
  ALL_KEY = "todo".freeze
  Category = Data.define(:key, :title, :entries) do
    def preview_entries
      entries.first(HomeCatalog::SHELF_SIZE)
    end

    def more_entries?
      entries.size > HomeCatalog::SHELF_SIZE
    end
  end

  GENRES = {
    action_adventure: ["action", "accion", "adventure", "aventura", "action adventure", "accion y aventura"],
    comedy: ["comedy", "comedia"],
    suspense: ["thriller", "suspense", "suspenso", "mystery", "misterio", "crime", "crimen", "policial"],
    sci_fi_fantasy: ["science fiction", "sci fi", "ciencia ficcion", "fantasy", "fantasia", "sci fi fantasy", "ciencia ficcion y fantasia"],
    drama: ["drama"],
    documentary: ["documentary", "documental"],
    horror: ["horror", "terror"],
    animation: ["animation", "animacion"],
    romance: ["romance", "romantica", "romantico"]
  }.freeze
  GENRE_KEYS = GENRES.flat_map { |key, names| names.map { |name| [name, key] } }.to_h.freeze

  def self.folder_key(name)
    slug = name.parameterize.presence || "origen"
    "carpeta-#{slug}-#{Digest::SHA256.hexdigest(name).first(12)}"
  end

  def initialize(items:, collections:)
    @items = items
    @collections = collections
  end

  def featured
    @items.where(kind: "movie").order(Arel.sql("artwork_path IS NULL"), file_modified_at: :desc, id: :asc).first ||
      @collections.where(kind: "series").order(Arel.sql("artwork_path IS NULL"), :title, :id).first ||
      @items.where(kind: %w[episode video]).order(file_modified_at: :desc, id: :asc).first ||
      @collections.where(kind: "album").order(Arel.sql("artwork_path IS NULL"), :title, :id).first ||
      @items.where(kind: "track").order(:title, :id).first
  end

  def category(key)
    return unless key.is_a?(String)

    if key == ALL_KEY
      entries = @items.includes(:media_collection).to_a + @collections.to_a
      return Category.new(key: ALL_KEY, title: I18n.t("home.all_catalog"), entries: alphabetically(entries))
    end

    categories = key.start_with?("carpeta-") ? folder_categories : editorial_categories
    categories.find { |category| category.key.to_s == key }
  end

  def folder_categories
    entries = @collections.to_a + standalone_items.includes(:media_collection).to_a
    entries.group_by(&:category).sort_by { |name, _| [MediaText.normalize(name), name] }.map do |name, contents|
      Category.new(key: self.class.folder_key(name), title: name, entries: alphabetically(contents))
    end
  end

  def editorial_categories
    groups = Hash.new { |categories, key| categories[key] = [] }
    @items.where(kind: "movie").order(file_modified_at: :desc, id: :asc).each do |film|
      keys = genre_keys(film.genres)
      keys << :argentine_cinema if MediaText.normalize(film.category) == "cine argentino"
      keys << (film.year < 1980 ? :classics : film.year - film.year % 10) if film.year
      add_to_categories(groups, film, keys.presence || [:movies])
    end

    episode_genres = @items.where(kind: "episode").where.not(media_collection_id: nil)
      .distinct.pluck(:media_collection_id, :genres)
      .group_by(&:first)
    @collections.where(kind: "series").order(:title, :id).each do |show|
      genres = episode_genres.fetch(show.id, []).flat_map(&:last)
      add_to_categories(groups, show, [series_key(show), *genre_keys(genres)])
    end
    standalone_items.where(kind: "episode").includes(:media_collection).order(:title, :id).each do |episode|
      add_to_categories(groups, episode, [series_key(episode), *genre_keys(episode.genres)])
    end

    @items.where(kind: "video").order(file_modified_at: :desc, id: :asc).each do |video|
      keys = genre_keys(video.genres)
      keys << :live_music if MediaText.normalize(video.category) == "recitales"
      keys << :talks if MediaText.normalize(video.category) == "charlas"
      keys << :documentary if MediaText.normalize(video.category) == "documentales"
      add_to_categories(groups, video, keys)
    end

    @collections.where(kind: "album", year: ...1980).order(year: :desc, title: :asc, id: :asc).each do |album|
      groups[:vintage_albums] << album
    end

    decades = groups.keys.grep(Integer).sort.reverse
    order = [:argentine_cinema, :live_music, :vintage_albums, :talks, :series, :anime,
      *GENRES.keys, :classics, *decades, :movies]
    order.filter_map do |key|
      next unless groups.key?(key)

      Category.new(key: key, title: category_title(key), entries: groups.fetch(key))
    end
  end

  private

  def standalone_items
    grouped_items = @items.where(kind: %w[episode track], media_collection_id: @collections.select(:id))
    @items.where.not(id: grouped_items.select(:id))
  end

  def alphabetically(entries)
    entries.sort_by { |entry| [MediaText.normalize(entry.title), entry.kind, entry.id] }
  end

  def genre_keys(genres)
    genres.flat_map { |genre| genre.split(/[\/|;,]/) }
      .filter_map { |genre| GENRE_KEYS[MediaText.normalize(genre)] }.uniq
  end

  def series_key(entry)
    %w[anime animes].include?(MediaText.normalize(entry.category)) ? :anime : :series
  end

  def add_to_categories(groups, entry, keys)
    keys.uniq.each { |key| groups[key] << entry }
  end

  def category_title(key)
    if key.is_a?(Integer)
      I18n.t("home.categories.decade", first_year: key, last_year: key + 9)
    else
      I18n.t("home.categories.#{key}")
    end
  end
end
