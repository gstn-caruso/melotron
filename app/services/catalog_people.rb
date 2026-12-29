class CatalogPeople
  Person = Data.define(:identity, :name, :works)

  def initialize(items:, collections:)
    @items = items
    @collections = collections
  end

  def find(identity)
    return unless identity

    name = nil
    works = ScreenPersonIdentity::ROLES.index_with { [] }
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

  private

  def scopes
    [@items.where(kind: "movie").with_catalog_metadata_identities,
      @collections.where(kind: "series").with_catalog_metadata_identities]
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
