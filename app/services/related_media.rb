class RelatedMedia
  def initialize(source, items: MediaItem.in_source(source))
    @items = items
    @collections = MediaCollection.in_source(source)
  end

  def for(entry, limit: 12)
    origin = features(entry)
    return [] if origin.empty?

    candidates = if entry.kind == "movie"
      @items.where(kind: "movie").where.not(id: entry.id).to_a
    else
      @collections.where(kind: "album").to_a + @items.where(kind: "track", media_collection_id: nil).to_a
    end
    identity = title_key(entry)
    candidates.reject! { |candidate| title_key(candidate) == identity }
    index = candidates.to_h { |candidate| [candidate, features(candidate)] }
    frequency = index.values.flat_map(&:keys).tally

    scores = index.filter_map do |candidate, attributes|
      score = (origin.keys & attributes.keys).sum do |key|
        weight = [origin.fetch(key), attributes.fetch(key)].min
        weight * (1 + Math.log((candidates.size + 1).fdiv(frequency.fetch(key))))
      end
      [candidate, score] if score.positive?
    end
    scores.sort_by { |candidate, score| [-score, MediaText.normalize(candidate.title), candidate.id] }
      .map(&:first).uniq { |candidate| title_key(candidate) }.first(limit)
  end

  private

  def features(entry)
    details = entry.catalog_details
    features = {}
    details.fetch(:genres).each { |name| add_feature(features, :topic, name, 2) }
    details.fetch(:tags).each { |name| add_feature(features, :topic, name, 5) }
    credits = details.fetch(:credits)
    credits["director"].each { |person| add_feature(features, :director, person.fetch("name"), 3) }
    credits["cast"].first(10).each { |person| add_feature(features, :cast, person.fetch("name"), 0.5) }
    credits["artist"].each { |person| add_feature(features, :artist, person.fetch("name"), 4) }
    features
  end

  def add_feature(features, kind, value, weight)
    name = MediaText.normalize(value)
    if kind == :topic
      name = name.sub(/ (?:film|movie)\z/, "")
      name = "science fiction" if name == "sci fi"
    end
    features[[kind, name]] = weight if name.present? && name != "various artists"
  end

  def title_key(entry)
    imdb_id = entry.imported_metadata.dig("imdb", "input_id") || entry.imported_metadata.dig("cinemeta", "imdb_id") || entry.local_imdb_id if entry.kind == "movie"
    return [entry.kind, imdb_id] if imdb_id

    [entry.kind, MediaText.normalize(entry.original_title.presence || entry.title), MediaText.normalize(entry.artist), entry.year]
  end
end
