# A reviewed local manifest is the only input to the initial classification.
# Each row must identify the exact available work in the current source.
class HomeThemeImport
  MAX_ROWS = 500
  MODELS = { "MediaItem" => MediaItem, "MediaCollection" => CatalogGroup,
    "Movie" => Movie, "Video" => Video, "Series" => Series }.freeze

  def initialize(source, rows)
    @source, @rows = source, rows
  end

  def call(apply: false)
    raise ArgumentError, "Manifest inválido" unless @rows.is_a?(Array) && @rows.size.between?(1, MAX_ROWS)

    MediaItem.transaction do
      entries = @rows.map { |row| [validate(row), row] }
      refs = entries.map { |entry, _| [entry.class.base_class.name, entry.id] }
      raise ArgumentError, "Obras duplicadas" unless refs.uniq.size == refs.size

      if apply
        entries.each do |entry, row|
          raise ArgumentError, "Identidad cambió" unless entry.lock_current_catalog_entry
          raise ArgumentError, "Identidad cambió" unless current?(entry, row)
          if row.key?("exclude")
            HomeTheme.exclude(entry, reason: row.fetch("exclude"), source: "editorial_review")
          else
            HomeTheme.record(entry, key: row.fetch("key"), source: "editorial_review")
          end
        end
      end
      { classified: entries.count { |_, row| row.key?("key") }, excluded: entries.count { |_, row| row.key?("exclude") }, applied: apply }
    end
  end

  private

  def validate(row)
    raise ArgumentError, "Fila inválida" unless row.is_a?(Hash) && row["id"].is_a?(Integer) && row["id"].positive? &&
      row["source_key"] == @source.key && row["identity"].is_a?(Array) && row["identity"].size == 6

    required = %w[id identity source_key type]
    valid_theme = row.keys.sort == (required + ["key"]).sort && HomeTheme::KEYS.include?(row["key"])
    valid_exclusion = row.keys.sort == (required + ["exclude"]).sort && HomeTheme::EXCLUSIONS.include?(row["exclude"])
    raise ArgumentError, "Clasificación inválida" unless valid_theme || valid_exclusion

    model = MODELS[row["type"]]
    entry = model&.in_source(@source)&.find_by(id: row["id"])
    raise ArgumentError, "Obra no disponible o identidad distinta: #{row["type"]}:#{row["id"]}" unless entry && current?(entry, row)

    entry
  end

  def current?(entry, row)
    eligible = if entry.is_a?(CatalogGroup)
      entry.kind == "series"
    else
      entry.kind == "movie" || (entry.kind == "video" && HomeThemeCatalog::DOCUMENTARY_CATEGORIES.include?(MediaText.normalize(entry.category)))
    end
    eligible && entry.available? && entry.source_key == @source.key && entry.catalog_identity == row["identity"]
  end
end
