class RecommendationSignals
  Rating = Data.define(:score, :imdb_rated)

  attr_reader :activities, :artists

  def self.for(profile, external:)
    activities = profile.media_activities.includes(:media_item).order(played_at: :desc).limit(250).to_a
    return new(activities: activities) unless external

    imported = profile.letterboxd_import
    new(activities: activities, watchlist: imported.fetch("watchlist", []), watched: imported.fetch("watched", []),
      ratings: imported.fetch("ratings", []) + imported.fetch("diary", []) + imported.fetch("reviews", []) + profile.letterboxd_feed,
      imdb_import: profile.imdb_import, artists: profile.lastfm_artists)
  end

  def initialize(activities:, artists: [], watchlist: [], watched: [], ratings: [], imdb_import: {})
    @activities = activities
    @artists = artists
    @watchlist = index(watchlist)
    @rated = index(ratings)
    @watched = index(watched + @rated.values)
    @imdb_import = imdb_import
    @imdb_index = ImdbItems.index(imdb_import)
  end

  def watched?(item)
    item.kind != "track" && match(@watched, item).present?
  end

  def watchlisted?(item)
    item.kind != "track" && match(@watchlist, item).present?
  end

  def rating_for(item)
    imdb_rating = ImdbItems.match(item, @imdb_import, @imdb_index)&.fetch("rating", nil) if @imdb_import.present?
    rating = [match(@rated, item)&.fetch("rating", 0).to_f, imdb_rating.to_f / 2].max
    Rating.new(rating, !!imdb_rating)
  end

  private

  def index(entries)
    entries.index_by { |entry| [MediaText.normalize(entry["title"]), entry["year"]] }
  end

  def match(entries, item)
    [item.title, item.original_title].compact.each do |title|
      name = MediaText.normalize(title)
      entry = entries[[name, item.year]] || entries[[name, 0]]
      return entry if entry
    end
    nil
  end
end
