# The available catalog (not the filesystem) defines each facet and its values.
# Membership is indexed once per listing: no cross joins, duplicate titles or per-result queries.
class CatalogFacets
  DATE_FIELDS = %i[decada anio].freeze
  SCREEN_CREDITS = { director: "director", elenco: "cast" }.freeze
  MUSIC_CREDITS = { artista: "artist", compositor: "composer", interprete: "performer" }.freeze
  PARAMETERS = [*DATE_FIELDS, :pais, *SCREEN_CREDITS.keys, *MUSIC_CREDITS.keys].freeze

  attr_reader :choices, :selected

  def initialize(entries:, requested:, music: false)
    credits = music ? MUSIC_CREDITS : SCREEN_CREDITS
    fields = [*DATE_FIELDS, :pais, *credits.keys]
    @values = fields.to_h { |field| [field, {}] }
    @memberships = fields.to_h { |field| [field, Hash.new { |hash, key| hash[key] = Set.new }] }
    entries.each do |entry|
      key = identity(entry)
      year = entry.display_year
      values = { anio: year, decada: (year / 10 * 10 if year),
        pais: entry.catalog_countries }
      details = entry.catalog_details.fetch(:credits)
      credits.each { |field, group| values[field] = Array(details[group]).filter_map { |person| person["name"] } }
      values.each { |field, value| Array(value).each { |label| register(field, label, key) } }
    end
    @choices = @values.filter_map do |field, labels|
      next if labels.empty?

      ordered = labels.values.sort_by { |label| DATE_FIELDS.include?(field) ? -label.to_i : MediaText.normalize(label) }
      [field, ordered.map { |label| [display_label(field, label), label] }]
    end.to_h
    @selected = requested.filter_map do |field, value|
      label = @values[field]&.fetch(MediaText.normalize(value.to_s), nil)
      [field, label] if label
    end.to_h
    @matched = @selected.map { |field, label| @memberships[field][MediaText.normalize(label)] }.reduce(:&)
  end

  def active?
    selected.any?
  end

  def filter(scope)
    return scope unless active?

    scope.where(id: @matched.filter_map { |model, id| id if model == scope.model.base_class })
  end

  def include?(entry)
    !active? || @matched.include?(identity(entry))
  end

  private

  def identity(entry)
    [entry.class.respond_to?(:base_class) ? entry.class.base_class : entry.class, entry.respond_to?(:id) ? entry.id : entry.identity]
  end

  def register(field, value, identity)
    label = value.to_s.squish.presence
    return unless label
    return if DATE_FIELDS.include?(field) && label.to_i <= 0

    normalized = MediaText.normalize(label)
    return if normalized.blank?

    @values[field][normalized] ||= label
    @memberships[field][normalized] << identity
  end

  def display_label(field, label)
    field == :decada ? "#{label}–#{label.to_i + 9}" : label
  end
end
