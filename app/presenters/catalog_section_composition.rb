# A published composition is advice about ordering and density, not an
# alternative catalogue. Only the current source-scoped shelves supply entries.
class CatalogSectionComposition
  VARIANTS = %w[standard compact featured_grid].freeze
  Block = Data.define(:key, :title, :variant, :entries)
  Proposal = Data.define(:shelf, :variant, :entries)

  attr_reader :blocks, :overflow

  def initialize(shelves:, payload:, pinned: [], reference:)
    @reference = reference
    @shelves = shelves
    @pinned = pinned.to_set
    @blocks = []
    @overflow = []
    compose(payload)
  end

  def active?
    @active || false
  end

  private

  def compose(payload)
    proposals = resolve(payload)
    return if proposals.empty?

    @active = true
    # A default append in an earlier shelf must not consume a later
    # explicitly selected reference.
    reserved = proposals.flat_map { |proposal| proposal.entries.map(&@reference) }.to_set
    seen = @pinned.dup
    ordered = proposals.map(&:shelf)
    (@shelves - ordered).each { |shelf| proposals << Proposal.new(shelf, "standard", []) }
    proposals.each do |proposal|
      selected = proposal.entries.reject { |entry| seen.include?(@reference.call(entry)) }
      defaults = proposal.shelf.entries.reject do |entry|
        ref = @reference.call(entry)
        reserved.include?(ref) || seen.include?(ref)
      end
      entries = (selected + defaults).uniq(&@reference).first(HomeCatalog::SHELF_SIZE)
      next if entries.empty?

      entries.each { |entry| seen.add(@reference.call(entry)) }
      @blocks << Block.new(proposal.shelf.key, proposal.shelf.title, proposal.variant, entries)
    end

    # Catalogue additions and unselected candidates still have a deterministic
    # supplementary grid. Full shelf/catalogue links are also kept by Rails.
    @overflow = @shelves.flat_map(&:entries).uniq(&@reference)
      .reject { |entry| seen.include?(@reference.call(entry)) }.first(HomeCatalog::SHELF_SIZE)
  end

  def resolve(payload)
    sections = payload["sections"] if payload.is_a?(Hash)
    return [] unless sections.is_a?(Array)

    by_key = @shelves.index_by(&:key)
    used_keys = Set.new
    used_refs = @pinned.dup
    sections.filter_map do |section|
      next unless section.is_a?(Hash) && VARIANTS.include?(section["variant"]) && section["entries"].is_a?(Array)
      shelf = by_key[section["key"]]
      next unless shelf && used_keys.add?(shelf.key)

      current = shelf.entries.index_by(&@reference)
      matching = section["entries"].filter_map { |ref| current[ref] if ref.is_a?(String) }
      next if matching.empty?

      entries = matching.reject { |entry| used_refs.include?(@reference.call(entry)) }.uniq(&@reference).first(HomeCatalog::SHELF_SIZE)
      entries.each { |entry| used_refs.add(@reference.call(entry)) }
      Proposal.new(shelf, section["variant"], entries)
    end
  end
end
