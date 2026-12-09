class Recommendations
  def initialize(profile, items)
    @profile = profile
    @items = items
  end

  def picks(limit: 12, external: true)
    @genre_weights = Hash.new(0)
    @category_weights = Hash.new(0)
    @artist_weights = Hash.new(0)
    @seen = {}
    @watchlist, @watched, @rated, imdb_index = {}, {}, {}, {}
    if external
      @watchlist = index(imported("watchlist"))
      @rated = index(imported("ratings") + imported("diary") + imported("reviews") + @profile.letterboxd_feed)
      @watched = index(imported("watched") + @rated.values)
      imdb_index = ImdbItems.index(@profile.imdb_import)
      @profile.lastfm_artists.each_with_index do |artist, rank|
        @artist_weights[MediaText.normalize(artist)] += 9 - rank / 6
      end
    end

    @profile.media_activities.includes(:media_item).order(played_at: :desc).limit(250).each do |activity|
      item = activity.media_item
      finished = activity.completed? || activity.completed_at.present?
      @seen[item.id] = true if finished || activity.favorite || activity.position > 15
      weight = activity.favorite ? 4 : 0
      weight += 2 if finished
      weight += 1 if !finished && activity.percent >= 25
      weight += (activity.rating - 3) * 2 if activity.rating
      learn(item, weight) unless weight.zero?
    end

    candidates = @items.order(file_modified_at: :desc, id: :asc).to_a
    candidates.each do |item|
      next unless item.kind == "movie" || item.kind == "video"

      imdb_rating = ImdbItems.match(item, @profile.imdb_import, imdb_index)&.fetch("rating", nil) if external
      @seen[item.id] = true if imdb_rating
      rating = [match(@rated, item)&.fetch("rating", 0).to_f, imdb_rating.to_f / 2].max
      learn(item, (rating - 3).ceil) if rating >= 3.5
    end

    used_collections = {}
    candidates.filter_map do |item|
      next if @seen[item.id] || (item.kind != "track" && match(@watched, item))

      weight = @category_weights[item.category] * 0.3
      weight += item.genres.sum { |genre| @genre_weights[MediaText.normalize(genre)] }
      weight += @artist_weights[MediaText.normalize(item.artist)] if item.artist.present?
      weight += 20 if item.kind != "track" && match(@watchlist, item)
      [item, weight]
    end.sort_by { |item, weight| [-weight, -item.file_modified_at.to_i, item.id] }.filter_map do |item, weight|
      next if weight <= 0
      next if item.media_collection_id && used_collections[item.media_collection_id]

      used_collections[item.media_collection_id] = true if item.media_collection_id
      item
    end.first(limit)
  end

  private

  def imported(type)
    @profile.letterboxd_import.fetch(type, [])
  end

  def learn(item, weight)
    item.genres.each { |genre| @genre_weights[MediaText.normalize(genre)] += weight }
    @category_weights[item.category] += weight
    @artist_weights[MediaText.normalize(item.artist)] += weight if item.artist.present?
  end

  def index(entries)
    entries.index_by { |entry| [MediaText.normalize(entry["title"]), entry["year"]] }
  end

  def match(entries, item)
    [item.title, item.original_title].compact.each do |title|
      name = MediaText.normalize(title)
      match = entries[[name, item.year]] || entries[[name, 0]]
      return match if match
    end
    nil
  end
end
