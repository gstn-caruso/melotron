class MovieCardScores
  Rating = Data.define(:value, :count) do
    def personal? = count.nil?

    def star_fills
      5.times.map { |index| ((value - index).clamp(0, 1) * 100).round }
    end
  end

  def initialize(entries, profile:)
    movies = entries.select { |entry| entry.is_a?(MediaItem) && entry.kind == "movie" }.uniq
    @ratings = {}
    @imdb_scores = CatalogScores.for(movies, "imdb")
    return if movies.empty?

    personal = Arel.sql("MAX(CASE WHEN profile_id = ? THEN rating END)", profile.id)
    MediaRating.where(media_item_id: movies.map(&:id)).group(:media_item_id)
      .pluck(:media_item_id, Arel.sql("AVG(rating)"), Arel.sql("COUNT(*)"), personal).each do |id, average, count, own|
      @ratings[id] = own ? Rating.new(value: own, count: nil) : Rating.new(value: average, count: count)
    end
  end

  def melotron(entry)
    @ratings[entry.id] if entry.is_a?(MediaItem) && entry.kind == "movie"
  end

  def imdb(entry)
    @imdb_scores[entry]
  end
end
