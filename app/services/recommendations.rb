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
    signals = RecommendationSignals.for(@profile, external: external)
    signals.artists.each_with_index do |artist, rank|
      @artist_weights[MediaText.normalize(artist)] += 9 - rank / 6
    end

    signals.activities.each do |activity|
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

      rating = signals.rating_for(item)
      @seen[item.id] = true if rating.imdb_rated
      learn(item, (rating.score - 3).ceil) if rating.score >= 3.5
    end

    used_collections = {}
    candidates.filter_map do |item|
      next if @seen[item.id] || signals.watched?(item)

      weight = @category_weights[item.category] * 0.3
      weight += item.genres.sum { |genre| @genre_weights[MediaText.normalize(genre)] }
      weight += @artist_weights[MediaText.normalize(item.artist)] if item.artist.present?
      weight += 20 if signals.watchlisted?(item)
      [item, weight]
    end.sort_by { |item, weight| [-weight, -item.file_modified_at.to_i, item.id] }.filter_map do |item, weight|
      next if weight <= 0
      next if item.media_collection_id && used_collections[item.media_collection_id]

      used_collections[item.media_collection_id] = true if item.media_collection_id
      item
    end.first(limit)
  end

  private

  def learn(item, weight)
    item.genres.each { |genre| @genre_weights[MediaText.normalize(genre)] += weight }
    @category_weights[item.category] += weight
    @artist_weights[MediaText.normalize(item.artist)] += weight if item.artist.present?
  end
end
