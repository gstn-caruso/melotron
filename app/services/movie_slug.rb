# A movie's public name is allocated once, not recomputed from mutable metadata.
# The same allocator is used by the backfill and by new indexed/direct records.
class MovieSlug
  SEGMENT = /[a-z0-9]+(?:-[a-z0-9]+)*/
  MAX_BASE_LENGTH = 100

  def self.valid?(value)
    value.is_a?(String) && value.bytesize <= 140 && value.match?(/\A#{SEGMENT}\z/)
  end

  def self.allocate(entry)
    title = entry.title.to_s.tr("_", " ").parameterize(locale: :en).first(MAX_BASE_LENGTH).sub(/-+\z/, "")
    year = entry.year&.to_s if entry.year&.between?(1000, 9999)
    base = title.presence || ["pelicula", year].compact.join("-")
    scope = entry.class.unscoped.where(source_key: entry.source_key)
    return base unless scope.exists?(movie_slug: base)

    qualified = year && title.present? ? "#{base}-#{year}" : base
    return qualified unless scope.exists?(movie_slug: qualified)

    suffix = 2
    suffix += 1 while scope.exists?(movie_slug: "#{qualified}-#{suffix}")
    "#{qualified}-#{suffix}"
  end

  def self.assign_missing!(relation)
    relation.where(kind: "movie", movie_slug: nil).find_each do |entry|
      entry.update_columns(movie_slug: allocate(entry))
    end
  end
end
