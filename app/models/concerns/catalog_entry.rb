module CatalogEntry
  extend ActiveSupport::Concern

  included do
    scope :in_source_key, ->(key) { where(source_key: key, available: true) }
    scope :in_source, ->(source) { in_source_key(source.key) }
    scope :matching, ->(query) { where("search_text LIKE ?", "%#{sanitize_sql_like(MediaText.normalize(query))}%") }
  end
end
