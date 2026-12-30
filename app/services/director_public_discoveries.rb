# Public research is independent of the source, but availability is a local
# catalogue question. No provider lookup, download or job happens on GET.
class DirectorPublicDiscoveries
  Result = Data.define(:filmography, :related, :local_related, :truncated)

  def initialize(source:, identity:, visible_items:, series:)
    @source, @identity, @visible_items, @series = source, identity, visible_items, series
  end

  def result
    return empty unless @identity.provider == "wikidata"
    publication = PublicWorkResearch.find_by(seed_kind: "director", seed_id: @identity.id)&.publication
    return empty unless publication

    ids = (publication.fetch("filmography") + publication.fetch("recommendations")).pluck("id")
    owned = owned_entries(ids)
    filmography = publication.fetch("filmography").reject { |work| owned.key?(work.fetch("id")) }
    related, local_related = [], []
    publication.fetch("recommendations").each do |work|
      copies = owned[work.fetch("id")]
      if copies
        entry = copies.one? && copies.first
        if entry && visible?(entry) && entry.available? && CatalogPublicIdentity.imdb_reference(entry) == work.fetch("id") &&
          other_director?(entry, work)
          local_related << [entry, work.fetch("facts").map { |fact| fact.except("qid") }]
        end
      else
        related << work
      end
    end
    Result.new(filmography, related, local_related, publication.fetch("truncated"))
  end

  private

  def empty = Result.new([], [], [], false)

  def owned_entries(ids)
    scopes = [Movie.where(source_key: @source.key), Series.where(source_key: @source.key)]
    DirectorWorkLookup.for_ids(scopes, ids, include_hints: true)
  end

  def visible?(entry)
    (entry.is_a?(Series) ? @series : @visible_items).exists?(id: entry.id)
  end

  def other_director?(entry, work)
    credits = entry.catalog_details.fetch(:credits).fetch("director")
    directors = credits.filter_map { |credit| ScreenPersonIdentity.from_credit(credit) }
    directors.any? && directors.size == credits.size && !directors.include?(@identity) &&
      directors.all? { |director| work.fetch("directors").include?(director.attributes) }
  end
end
