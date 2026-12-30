module CatalogEntry
  extend ActiveSupport::Concern

  included do
    scope :in_source_key, ->(key) { where(source_key: key, available: true) }
    scope :in_source, ->(source) { in_source_key(source.key) }
    scope :matching, ->(query) {
      pattern = "%#{sanitize_sql_like(MediaText.normalize(query))}%"
      where("search_text LIKE ? OR manual_search_text LIKE ?", pattern, pattern)
    }
    scope :order_display_title, -> { order(display_title_expression, :id) }
    scope :order_display_year, -> { order(display_year_expression.desc) }
  end

  # Reindexing may keep the ID while changing the concrete STI kind. Treat
  # a stale instance like unavailable work, not as a fatal missing record.
  # Rescue only the reload/lock itself, never exceptions in the caller's work.
  def reload_current_catalog_entry
    expected = [source_key, kind]
    reload
    self if [source_key, kind] == expected
  rescue ActiveRecord::RecordNotFound
    nil
  end

  def lock_current_catalog_entry
    expected = [source_key, kind]
    lock!
    self if [source_key, kind] == expected
  rescue ActiveRecord::RecordNotFound
    nil
  end

  def with_current_catalog_lock
    self.class.transaction do
      yield if lock_current_catalog_entry
    end
  end

  class_methods do
    def display_title_expression
      Arel.sql("COALESCE(json_extract(#{table_name}.manual_metadata, '$.title'), #{table_name}.title)")
    end

    def display_year_expression
      Arel.sql("COALESCE(json_extract(#{table_name}.manual_metadata, '$.year'), #{table_name}.year)")
    end
  end
end
