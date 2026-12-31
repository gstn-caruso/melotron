class CatalogPeople
  FeaturedPerson = Data.define(:identity, :name, :work_refs) do
    def count = work_refs.size
  end
  FEATURED_RANK = 3
  Person = Data.define(:identity, :name, :works)

  def initialize(items:, collections:)
    @items = items
    @collections = collections
  end

  def find(identity, role: nil)
    return unless identity

    name = nil
    roles = role ? [role] : ScreenPersonIdentity::ROLES
    return unless (roles - ScreenPersonIdentity::ROLES).empty?

    works = roles.index_with { [] }
    scopes.each do |scope|
      candidates(scope, identity).find_each(batch_size: 100) do |entry|
        sources = entry.imported_metadata
        works.each do |role, entries|
          person = entry.screen_credits(role, sources: sources).find { |credit| ScreenPersonIdentity.from_credit(credit) == identity }
          next unless person

          name ||= person.fetch("name")
          entries << entry
        end
      end
    end
    return unless name

    works.transform_values! { |entries| entries.sort_by { |entry| [-entry.display_year.to_i, entry.display_title, entry.id] } }
    Person.new(identity, name, works)
  end

  def featured_directors
    featured("director", [scopes.first], distinct_filmographies: true)
  end

  def featured_cast
    featured("cast", scopes)
  end

  # One shared profile per public identity, interleaving the two shelves so
  # a bounded enrichment pass can progress on both without new workers.
  def featured_people
    directors, cast = featured_directors, featured_cast
    [directors.size, cast.size].max.times.flat_map { |index| [directors[index], cast[index]].compact }.uniq(&:identity)
  end

  private

  def scopes
    [@items.where(kind: "movie").with_catalog_metadata_identities,
      @collections.where(kind: "series").with_catalog_metadata_identities]
  end

  # Count exact effective credits on visible root works, once per identity
  # per work (never one per episode or per character).
  def featured(role, scopes, distinct_filmographies: false)
    filmographies = Hash.new { |hash, identity| hash[identity] = Set.new }
    names = {}
    scopes.each do |scope|
      role_candidates(scope, role).find_each(batch_size: 100) do |entry|
        entry.screen_credits(role).each do |credit|
          identity = ScreenPersonIdentity.from_credit(credit)
          next unless identity&.provider == "wikidata"
          names[identity] ||= credit.fetch("name")
          filmographies[identity].add([entry.kind, entry.id])
        end
      end
    end
    ranked = filmographies.keys.sort_by { |identity| [-filmographies.fetch(identity).size, MediaText.normalize(names.fetch(identity)), identity.id] }
    # Exact same sets identify co-directors sharing a complete local
    # filmography. Do not apply this rule to different acting credits.
    ranked = ranked.uniq { |identity| filmographies.fetch(identity) } if distinct_filmographies
    cutoff = filmographies.fetch(ranked[FEATURED_RANK - 1]).size if ranked.size >= FEATURED_RANK
    ranked.take_while { |identity| !cutoff || filmographies.fetch(identity).size >= cutoff }.map do |identity|
      FeaturedPerson.new(identity, names.fetch(identity), filmographies.fetch(identity).freeze)
    end
  end

  def role_candidates(scope, role)
    path = "$.credits.#{role}"
    scope.where(<<~SQL, path, path, path)
      EXISTS (SELECT 1 FROM json_each(nfo_metadata, ?) AS person
        WHERE CASE WHEN person.type = 'object' THEN json_extract(person.value, '$.person.provider') = 'wikidata' END) OR
      EXISTS (SELECT 1 FROM json_each(manual_metadata, ?) AS person
        WHERE CASE WHEN person.type = 'object' THEN json_extract(person.value, '$.person.provider') = 'wikidata' END) OR
      EXISTS (SELECT 1 FROM json_each(catalog_metadata, '$.sources') AS provider
        WHERE CASE WHEN provider.type = 'object' THEN EXISTS (
          SELECT 1 FROM json_each(provider.value, ?) AS person
          WHERE CASE WHEN person.type = 'object' THEN json_extract(person.value, '$.person.provider') = 'wikidata' END
        ) END)
    SQL
  end

  def candidates(scope, identity)
    # The provider ID only selects candidates; the entry then validates the
    # metadata identity and the specific person's role before rendering any link.
    scope.where(<<~SQL, identity.id, identity.id, identity.id)
      EXISTS (SELECT 1 FROM json_tree(nfo_metadata) WHERE key = 'id' AND atom = ?) OR
      EXISTS (SELECT 1 FROM json_tree(catalog_metadata) WHERE key = 'id' AND atom = ?) OR
      EXISTS (SELECT 1 FROM json_tree(manual_metadata) WHERE key = 'id' AND atom = ?)
    SQL
  end
end
