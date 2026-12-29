class CatalogRecommendations
  LIMIT = 10
  HISTORY_PER_TAB = 8
  FILM_TABS = %w[movies series videos].freeze
  MUSIC_TABS = %w[music concerts].freeze
  ITEM_TABS = { "movie" => "movies", "episode" => "series", "track" => "music", "video" => "videos" }.freeze
  COLLECTION_TABS = { "album" => "music", "series" => "series" }.freeze
  Candidate = Data.define(:tab, :title, :reference, :topics)

  def initialize(source)
    @items = MediaItem.in_source(source)
    @collections = MediaCollection.in_source(source)
    @candidates = Hash.new { |groups, tab| groups[tab] = [] }
    @candidate_by_item = {}
    index_catalog
  end

  def for(profile)
    played_ids = profile.media_activities.played.where(media_item_id: @items.select(:id))
      .order(played_at: :desc, id: :desc).pluck(:media_item_id)
    played = played_ids.filter_map { |id| @candidate_by_item[id] }.uniq
    history = played.group_by(&:tab).transform_values { |entries| entries.first(HISTORY_PER_TAB) }
    seen = played.to_set

    (FILM_TABS + MUSIC_TABS).index_with do |tab|
      preferences = preferences_for(tab, history)
      @candidates.fetch(tab, []).filter_map do |candidate|
        next if seen.include?(candidate)

        score = candidate.topics.sum { |topic, weight| preferences.fetch(topic, 0) * weight }
        [candidate, score] if score.positive?
      end.sort_by { |candidate, score| [-score, candidate.title, candidate.reference.last] }
        .first(LIMIT).map { |candidate, _| candidate.reference }
    end
  end

  private

  def index_catalog
    items = @items.includes(:media_collection).to_a
    members = items.group_by(&:media_collection_id)
    @collections.where(kind: COLLECTION_TABS.keys).each do |collection|
      entries = members.fetch(collection.id, [])
      next if entries.empty?

      register(COLLECTION_TABS.fetch(collection.kind), ["collection", collection.id], collection.title, entries, collection: collection)
    end
    ConcertCatalog.new(items: @items).concerts.each do |concert|
      register("concerts", ["concert", concert.identity], concert.title, concert.recordings.map(&:video))
    end
    items.each do |item|
      tab = ITEM_TABS[item.kind]
      next unless tab && !@candidate_by_item.key?(item.id)

      register(tab, ["item", item.id], item.title, [item])
    end
  end

  def register(tab, reference, title, members, collection: nil)
    topics = {}
    records = collection ? [collection, *members] : members
    records.each do |record|
      metadata = record.catalog_topics
      metadata.fetch(:tags).each { |tag| add_topic(topics, tag, 3) }
      metadata.fetch(:genres).each { |genre| add_topic(topics, genre, 1) }
    end
    candidate = Candidate.new(tab, MediaText.normalize(title), reference, topics)
    @candidates[tab] << candidate
    members.each { |item| @candidate_by_item[item.id] = candidate }
  end

  def add_topic(topics, name, weight)
    key = MediaText.normalize(name)
    topics[key] = weight if key.present? && weight > topics.fetch(key, 0)
  end

  def preferences_for(tab, history)
    related_tabs = MUSIC_TABS.include?(tab) ? MUSIC_TABS : FILM_TABS
    preferences = Hash.new(0)
    related_tabs.each do |origin|
      relevance = origin == tab ? 2.0 : 1.0
      history.fetch(origin, []).each_with_index do |candidate, rank|
        candidate.topics.each do |topic, weight|
          preferences[topic] += weight * relevance / (rank + 1)
        end
      end
    end
    preferences
  end
end
