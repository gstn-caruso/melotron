class CatalogScores
  ORDERS = %w[imdb rotten_tomatoes average profiles].freeze

  def self.for(entries, order)
    titles = entries.select { |entry| entry.kind == "series" || MediaItem::SCREEN_KINDS.include?(entry.kind) }
    return profile_scores(titles) if order == "profiles"

    episodes = titles.select { |title| title.kind == "episode" }
    ActiveRecord::Associations::Preloader.new(records: episodes, associations: { media_collection: :imdb_match_decisions }).call
    associations = []
    associations << :imdb_title_match if order != "rotten_tomatoes"
    associations.concat([:film_sources, :imdb_match_decisions]) if order != "imdb"
    ActiveRecord::Associations::Preloader.new(records: titles, associations: associations).call

    titles.each_with_object({}) do |title, scores|
      score = external_score(title, order)
      scores[title] = score if score
    end
  end

  def self.profile_scores(titles)
    titles.group_by(&:class).each_with_object({}) do |(model, entries), scores|
      title_key = model == MediaCollection ? :media_collection_id : :media_item_id
      averages = MediaRating.where(title_key => entries.map(&:id)).group(title_key).average(:rating)
      entries.each { |entry| scores[entry] = averages.fetch(entry.id) if averages.key?(entry.id) }
    end
  end

  def self.external_score(title, order)
    return title.imdb_score if order == "imdb"

    tomatoes = title.external_film_sources["rotten_tomatoes"]&.rating
    return tomatoes if order == "rotten_tomatoes"

    available = [title.imdb_score, (tomatoes / 10.0 if tomatoes)].compact
    available.sum / available.size if available.any?
  end

  private_class_method :profile_scores, :external_score
end
