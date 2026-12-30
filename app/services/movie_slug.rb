# A movie's public name is allocated once, not recomputed from mutable metadata.
class MovieSlug
  SEGMENT = CatalogSlug::SEGMENT
  ALLOCATOR = CatalogSlug.new(kind: "movie", column: :movie_slug, fallback: "pelicula")

  def self.valid?(value) = CatalogSlug.valid?(value)
  def self.allocate(entry) = ALLOCATOR.allocate(entry)
  def self.assign_missing!(relation) = ALLOCATOR.assign_missing!(relation)
end
