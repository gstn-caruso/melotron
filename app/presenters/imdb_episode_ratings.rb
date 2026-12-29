# Compare the public scores of locally available episodes. The official dataset
# must confirm the episode position; a local or legacy rating alone cannot do so.
class ImdbEpisodeRatings
  Episode = Data.define(:entry, :season, :number, :imdb_id, :rating) do
    def score_band
      case rating
      when 9..10 then "excellent"
      when 7...9 then "good"
      when 5...7 then "fair"
      when 1...5 then "low"
      else "missing"
      end
    end
  end

  Season = Data.define(:number, :episodes) do
    def rated_count
      ratings.size
    end

    def average
      ratings.sum / rated_count if rated_count >= 2
    end

    private

    def ratings
      episodes.filter_map(&:rating)
    end
  end

  attr_reader :seasons

  def initialize(series, entries)
    @parent_id = series.official_imdb_match&.imdb_id || series.local_imdb_id
    episodes = entries.select { |entry| entry.kind == "episode" }.map { |entry| episode_for(entry) }
    @seasons = distinct_positions(episodes).group_by(&:season).sort_by { |season, _| season || Float::INFINITY }.map do |season, season_episodes|
      Season.new(season, season_episodes.sort_by { |episode| episode.number || Float::INFINITY })
    end
  end

  private

  def episode_for(entry)
    match = entry.official_imdb_match
    metadata = entry.imported_metadata.fetch("imdb", {})
    if confirmed_position?(entry, match, metadata)
      Episode.new(entry, metadata["season_number"], metadata["episode_number"], match.imdb_id,
        ImdbItems.community_rating(match.rating))
    else
      Episode.new(entry, entry.season, entry.episode, nil, nil)
    end
  end

  def confirmed_position?(entry, match, metadata)
    return false unless match && ImdbItems::ID.match?(match.imdb_id)
    return false unless metadata["input_id"] == match.imdb_id
    return false unless ImdbItems::ID.match?(@parent_id.to_s) && metadata["parent_imdb_id"] == @parent_id

    season, number = metadata.values_at("season_number", "episode_number")
    valid_number?(season) && valid_number?(number) &&
      (!entry.season || entry.season == season) && (!entry.episode || entry.episode == number)
  end

  def valid_number?(number)
    number.is_a?(Integer) && number >= 0
  end

  def distinct_positions(episodes)
    # Alternate local files for the same numbered episode belong to one cell.
    # A conflicting identity is not a verified score for that position.
    conflicting_ids = episodes.select(&:imdb_id).group_by(&:imdb_id).filter_map do |id, variants|
      id if variants.map { |episode| [episode.season, episode.number] }.uniq.size > 1
    end.to_set
    episodes.group_by { |episode| episode.season && episode.number ? [episode.season, episode.number] : episode.entry.id }.values.map do |variants|
      confirmed = variants.select(&:imdb_id)
      if confirmed.none? { |episode| conflicting_ids.include?(episode.imdb_id) } &&
          confirmed.map(&:imdb_id).uniq.size == 1 && confirmed.filter_map(&:rating).uniq.size <= 1
        confirmed.find(&:rating) || confirmed.first
      else
        first = variants.first
        Episode.new(first.entry, first.season, first.number, nil, nil)
      end
    end
  end
end
