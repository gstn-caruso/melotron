# Public names are reserved once per source, including unavailable works.
class CatalogSlug
  SEGMENT = /[a-z0-9]+(?:-[a-z0-9]+)*/
  MAX_BASE_LENGTH = 100

  def self.valid?(value)
    value.is_a?(String) && value.ascii_only? && value.bytesize <= 140 && value.match?(/\A#{SEGMENT}\z/)
  end

  def initialize(kind:, column:, fallback:)
    @kind, @column, @fallback = kind, column, fallback
  end

  def allocate(entry)
    title = entry.title.to_s.tr("_", " ").parameterize(locale: :en).first(MAX_BASE_LENGTH).sub(/-+\z/, "")
    year = entry.year&.to_s if entry.year&.between?(1000, 9999)
    base = title.presence || [@fallback, year].compact.join("-")
    scope = entry.class.base_class.unscoped.where(source_key: entry.source_key)
    return base unless scope.exists?(@column => base)

    qualified = year && title.present? ? "#{base}-#{year}" : base
    return qualified unless scope.exists?(@column => qualified)

    suffix = 2
    suffix += 1 while scope.exists?(@column => "#{qualified}-#{suffix}")
    "#{qualified}-#{suffix}"
  end

  def assign_missing!(relation)
    relation.where(kind: @kind, @column => nil).find_each do |entry|
      entry.update_columns(@column => allocate(entry))
    end
  end
end
