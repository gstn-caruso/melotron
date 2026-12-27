class Recommendations
  def initialize(profile, items)
    @profile = profile
    @items = items
  end

  def picks(limit: 12, external: true)
    signals = RecommendationSignals.for(@profile, external: external)
    candidates = @items.order(file_modified_at: :desc, id: :asc).to_a
    HomeRecommendationRanking.new(signals).picks(candidates, limit: limit)
  end
end
