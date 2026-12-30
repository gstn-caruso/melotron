# A series' public name includes its independent OVA/OAD release identity.
class SeriesSlug
  SEGMENT = CatalogSlug::SEGMENT
  ALLOCATOR = CatalogSlug.new(kind: "series", column: :series_slug, fallback: "serie")

  def self.valid?(value) = CatalogSlug.valid?(value)
  def self.allocate(entry) = ALLOCATOR.allocate(entry)
  def self.assign_missing!(relation) = ALLOCATOR.assign_missing!(relation)
end
