class CatalogPeople
  Director = Data.define(:identity, :name, :work_ids) do
    def count = work_ids.size
  end
  # Wikidata P21: male/trans man and female/trans woman. Never infer
  # membership from a name or expose the claims in rendered cards.
  DIRECTOR_GENDERS = [
    Set["Q6581097", "Q2449503"].freeze,
    Set["Q6581072", "Q1052281"].freeze
  ].freeze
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
        credits = entry.catalog_details.fetch(:credits)
        works.each do |role, entries|
          person = credits.fetch(role).find { |credit| ScreenPersonIdentity.from_credit(credit) == identity }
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

  # Ranking uses current, effective local credits; P21 claims must come
  # from the identity-bound Wikidata payload, never from a name or manual guess.
  def featured_directors
    filmographies = Hash.new { |hash, identity| hash[identity] = Set.new }
    names = {}
    claims = Hash.new { |hash, identity| hash[identity] = Set.new }
    director_candidates.find_each(batch_size: 100) do |entry|
      sources = entry.imported_metadata
      directors = entry.catalog_directors(sources: sources)
      identities = directors.filter_map do |credit|
        identity = ScreenPersonIdentity.from_credit(credit)
        next unless identity&.provider == "wikidata"

        names[identity] ||= credit.fetch("name")
        identity
      end.uniq
      identities.each { |identity| filmographies[identity].add(entry.id) }
      Array(sources.dig("wikidata", "credits", "director")).each do |credit|
        identity = ScreenPersonIdentity.from_credit(credit)
        next unless identities.include?(identity)

        claims[identity].merge(Array(credit["gender_claims"]))
      end
    end
    ranked = filmographies.keys.sort_by { |identity| [-filmographies.fetch(identity).size, MediaText.normalize(names.fetch(identity)), identity.id] }
    groups = DIRECTOR_GENDERS.map do |gender|
      ranked.select do |identity|
        evidence = claims.fetch(identity, Set.new)
        evidence.any? && evidence.subset?(gender)
      end
    end
    # Alternating the two lists, skip only an exactly identical set of local
    # directed works. Co-directors keep their own individual identities/pages.
    selected = Set.new
    3.times.flat_map do
      groups.filter_map do |group|
        group.shift while group.any? && selected.include?(filmographies.fetch(group.first))
        identity = group.shift
        next unless identity

        selected.add(filmographies.fetch(identity))
        Director.new(identity, names.fetch(identity), filmographies.fetch(identity).freeze)
      end
    end
  end

  private

  def scopes
    [@items.where(kind: "movie").with_catalog_metadata_identities,
      @collections.where(kind: "series").with_catalog_metadata_identities]
  end

  def director_candidates
    # Include any movie with an identified director, even if P21 was absent
    # on that work: all visible works contribute to the ranking. The entry
    # still checks metadata identity and manual override before counting it.
    scopes.first.where(<<~SQL)
      EXISTS (SELECT 1 FROM json_each(nfo_metadata, '$.credits.director') AS director
        WHERE CASE WHEN director.type = 'object' THEN json_extract(director.value, '$.person.provider') = 'wikidata' END) OR
      EXISTS (SELECT 1 FROM json_each(manual_metadata, '$.credits.director') AS director
        WHERE CASE WHEN director.type = 'object' THEN json_extract(director.value, '$.person.provider') = 'wikidata' END) OR
      EXISTS (SELECT 1 FROM json_each(catalog_metadata, '$.sources') AS provider
        WHERE CASE WHEN provider.type = 'object' THEN EXISTS (
          SELECT 1 FROM json_each(provider.value, '$.credits.director') AS director
          WHERE CASE WHEN director.type = 'object' THEN json_extract(director.value, '$.person.provider') = 'wikidata' END
        ) END)
    SQL
  end

  def candidates(scope, identity)
    # The provider ID only selects candidates; the entry then validates the
    # metadata identity and the specific person's role before rendering any link.
    scope.where(<<~SQL, identity.id, identity.id)
      EXISTS (SELECT 1 FROM json_tree(nfo_metadata) WHERE key = 'id' AND atom = ?) OR
      EXISTS (SELECT 1 FROM json_tree(catalog_metadata) WHERE key = 'id' AND atom = ?)
    SQL
  end
end
