require "test_helper"

class CatalogSectionCompositionTest < ActiveSupport::TestCase
  Shelf = Data.define(:key, :title, :entries)
  Entry = Data.define(:reference)
  def entry(ref) = Entry.new(ref)

  test "persisted order and variants stay inside current shelves, reserving later choices" do
    a, b, c, d = %w[item:1 item:2 collection:1 saga:1].map { |ref| entry(ref) }
    shelves = [Shelf.new("first", "Primera", [a,b,c]), Shelf.new("second", "Segunda", [a,d])]
    payload = { "sections" => [
      { "key" => "second", "variant" => "featured_grid", "entries" => %w[saga:1 item:3 item:2] },
      { "key" => "first", "variant" => "compact", "entries" => %w[item:1 item:2] }
    ] }
    composition = CatalogSectionComposition.new(shelves: shelves, payload: payload, reference: ->(entry) { entry.reference })
    assert composition.active?
    assert_equal ["second", "first"], composition.blocks.map(&:key)
    assert_equal ["featured_grid", "compact"], composition.blocks.map(&:variant)
    assert_equal [[d], [a,b,c]], composition.blocks.map(&:entries)
    assert_empty composition.overflow
  end

  test "unknown plans fall back; a valid partial plan skips pinned entries and appends omitted shelves" do
    a, b, c = %w[item:1 item:2 collection:1].map { |ref| entry(ref) }
    shelves = [Shelf.new("first", "Primera", [a,b]), Shelf.new("second", "Segunda", [c])]
    invalid = { "sections" => [{ "key" => "first", "variant" => "<script>", "entries" => [a.reference] }] }
    refute CatalogSectionComposition.new(shelves: shelves, payload: invalid, reference: ->(entry) { entry.reference }).active?
    valid = { "sections" => [{ "key" => "first", "variant" => "standard", "entries" => [a.reference] }] }
    composition = CatalogSectionComposition.new(shelves: shelves, payload: valid, pinned: [a.reference], reference: ->(entry) { entry.reference })
    assert composition.active?
    assert_equal [[b], [c]], composition.blocks.map(&:entries)
  end

  test "unselected current entries survive in a bounded supplemental grid" do
    entries = (1..24).map { |id| entry("item:#{id}") }
    shelf = Shelf.new("first", "Primera", entries)
    payload = { "sections" => [{ "key" => "first", "variant" => "standard", "entries" => entries.first(12).map(&:reference) }] }
    composition = CatalogSectionComposition.new(shelves: [shelf], payload: payload, reference: ->(entry) { entry.reference })
    assert_equal entries.first(12), composition.blocks.sole.entries
    assert_equal entries.last(12), composition.overflow
  end
end
