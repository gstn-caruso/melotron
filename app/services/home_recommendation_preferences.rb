class HomeRecommendationPreferences
  def initialize(signals, candidates)
    @signals = signals
    @genre_weights = Hash.new(0)
    @category_weights = Hash.new(0)
    @artist_weights = Hash.new(0)
    @seen = Set.new

    signals.artists.each_with_index do |artist, rank|
      @artist_weights[MediaText.normalize(artist)] += 9 - rank / 6
    end
    signals.activities.each { |activity| learn_activity(activity) }
    candidates.each { |item| learn_rating(item) }
  end

  def eligible?(item)
    !@seen.include?(item.id) && !@signals.watched?(item)
  end

  def score(item)
    weight = @category_weights[item.category] * 0.3
    weight += item.genres.sum { |genre| @genre_weights[MediaText.normalize(genre)] }
    weight += @artist_weights[MediaText.normalize(item.artist)] if item.artist.present?
    weight += 20 if @signals.watchlisted?(item)
    weight
  end

  private

  def learn_activity(activity)
    item = activity.media_item
    finished = activity.completed? || activity.completed_at.present?
    @seen << item.id if finished || activity.favorite || activity.position > 15
    weight = activity.favorite ? 4 : 0
    weight += 2 if finished
    weight += 1 if !finished && activity.percent >= 25
    weight += (activity.rating - 3) * 2 if activity.rating
    learn(item, weight) unless weight.zero?
  end

  def learn_rating(item)
    return unless item.kind.in?(%w[movie video])

    rating = @signals.rating_for(item)
    @seen << item.id if rating.imdb_rated
    learn(item, (rating.score - 3).ceil) if rating.score >= 3.5
  end

  def learn(item, weight)
    item.genres.each { |genre| @genre_weights[MediaText.normalize(genre)] += weight }
    @category_weights[item.category] += weight
    @artist_weights[MediaText.normalize(item.artist)] += weight if item.artist.present?
  end
end
