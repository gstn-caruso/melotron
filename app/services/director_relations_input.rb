require "digest"
require Rails.root.join("lib/melotron_codex_saga/director_relations_protocol")

# Catalogue facts, never file paths, playback or profile data.
class DirectorRelationsInput
  Contract = MelotronCodexSaga::DirectorRelationsProtocol
  attr_reader :identity, :candidates, :entries

  def initialize(source:, identity:, items: Movie.in_source(source), series: Series.in_source(source))
    @identity = identity
    rows = [items, series].flat_map { |scope| scope.with_catalog_metadata_identities.find_each.filter_map { |entry| describe(entry) } }
    # Ambiguous aliases are not a basis for recommending a work.
    rows = rows.group_by { |row| row.fetch(:descriptor).fetch("id") }.values.filter_map do |group|
      group.first if group.one?
    end
    own, others = rows.partition { |row| row.fetch(:directors).include?(identity) }
    @entries = {}
    @candidates = []
    return if own.empty?

    seed_facts = own.flat_map { |row| row.fetch(:facts) }.uniq
    @candidates = others.filter_map do |row|
      facts = (row.fetch(:facts) & seed_facts).sort_by { |fact| [fact["type"] == "genre" ? 1 : 0, fact.fetch("value")] }.first(8)
      next unless facts.any? { |fact| fact.fetch("type") != "genre" }

      descriptor = row.fetch(:descriptor)
      @entries[descriptor.fetch("id")] = row.fetch(:entry)
      descriptor.merge("facts" => facts)
    end.sort_by { |row| [-row.fetch("facts").count { |fact| fact.fetch("type") != "genre" }, row.fetch("id")] }.first(Contract::MAX_CANDIDATES)
    @seed_signature = own.map { |row| [row.fetch(:descriptor), row.fetch(:facts)] }.sort_by { |descriptor, _| descriptor.fetch("id") }
  end

  def signature
    Digest::SHA256.hexdigest([identity.attributes, @seed_signature, candidates].to_json)
  end

  def inventory
    Contract.validate_inventory("director" => identity.attributes, "candidates" => candidates)
  end

  def publication(selection)
    Contract.validate_result(inventory, selection)
    selection.fetch("selections").map do |choice|
      row = candidates.find { |candidate| candidate.fetch("id") == choice.fetch("id") }
      row.except("facts").merge("facts" => choice.fetch("evidence").map { |index| row.fetch("facts").fetch(index) })
    end
  end

  def valid_card(card)
    row = candidates.find { |candidate| candidate.fetch("id") == card["id"] }
    return unless row && row.except("facts") == card.except("facts") &&
      card["facts"].is_a?(Array) && card["facts"].size.between?(1, 2) &&
      (card["facts"] - row.fetch("facts")).empty? && card["facts"].any? { |fact| fact["type"] != "genre" }

    entries.fetch(row.fetch("id"))
  end

  private

  def describe(entry)
    id = CatalogPublicIdentity.imdb_reference(entry)
    return unless Contract.imdb?(id)

    details = entry.catalog_details
    credits = details.fetch(:credits).fetch("director")
    directors = credits.filter_map { |credit| ScreenPersonIdentity.from_credit(credit) }
    # An unidentified director might be the seed. The source must demonstrate
    # an identified direction credit, not just a name, before selection.
    return if credits.empty? || directors.size != credits.size ||
      directors.any? { |director| director.provider != identity.provider }

    descriptor = { "id" => id, "kind" => entry.kind, "title" => entry.display_title,
      "year" => entry.display_year, "directors" => directors.map(&:attributes).uniq.sort_by { |value| value.fetch("id") } }
    return unless Contract.descriptor?(descriptor)

    facts = %w[tag genre].flat_map do |type|
      Array(details[type == "tag" ? :tags : :genres]).grep(String).filter_map do |name|
        value = name.squish
        { "type" => type, "value" => value } if Contract.text?(value, 80)
      end
    end.uniq.sort_by { |fact| [fact.fetch("type"), fact.fetch("value")] }
    { entry: entry, descriptor: descriptor, directors: directors, facts: facts }
  end
end
