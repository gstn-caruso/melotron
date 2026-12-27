class HomeRecommendationRanking
  def initialize(signals)
    @signals = signals
  end

  def picks(candidates, limit:)
    preferences = HomeRecommendationPreferences.new(@signals, candidates)
    ranked = candidates.filter_map do |item|
      next unless preferences.eligible?(item)

      score = preferences.score(item)
      [item, score] if score.positive?
    end.sort_by { |item, score| [-score, -item.file_modified_at.to_i, item.id] }

    used_collections = Set.new
    ranked.filter_map do |item, _score|
      next if item.media_collection_id && !used_collections.add?(item.media_collection_id)

      item
    end.first(limit)
  end
end
