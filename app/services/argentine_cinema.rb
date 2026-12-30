# A special editorial shelf, not a new genre or a new catalogue type.
# The same effective country/folder policy drives the classic and themed Home.
class ArgentineCinema
  KEY = "argentine_cinema".freeze

  def self.ids(items)
    HomeEditorialEntries.for(items.where(kind: "movie")).select(&:argentine?).map(&:id)
  end

  def self.rank(items, references)
    return [] if references.empty?

    entries = items.where(kind: "movie", id: references.map(&:id)).with_catalog_metadata_identities.to_a
    scores = CatalogScores.for(entries, "imdb")
    entries.sort_by do |entry|
      score = scores[entry]
      [score ? 0 : 1, -(score || 0), MediaText.normalize(entry.display_title), entry.display_title, entry.id]
    end.map { |entry| HomeCatalog::Reference.new(:item, entry.id) }
  end
end
