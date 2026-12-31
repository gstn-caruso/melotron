# Independent ISO selector registry and vendored Natural Earth geometry.
# No geocoding, tiles or remote lookup.
class TelevisionMap
  Country = Data.define(:code, :labels, :path, :point) do
    def name(locale = I18n.locale) = labels.fetch(locale.to_s, labels.fetch("en"))
    def geometry? = path.present? || point.present?
  end

  def initialize(rows: JSON.parse(Rails.root.join("config/tv/world.json").read), registry: JSON.parse(Rails.root.join("config/tv/countries.json").read))
    geometry = rows.select { |row| row["code"] }.index_by { |row| row["code"] }
    @countries = registry.to_h do |row|
      code = row.fetch("code")
      shape = geometry.fetch(code, {})
      [code, Country.new(code: code, labels: row.slice("es", "en").freeze, path: shape["path"], point: shape["point"])]
    end.freeze
    @features = rows.map do |row|
      @countries[row["code"]] || Country.new(code: nil, labels: row.slice("es", "en").freeze, path: row["path"], point: row["point"])
    end.freeze
  end

  attr_reader :features

  def countries = @countries.values.sort_by { |country| MediaText.normalize(country.name) }
  def options = countries.map { |country| [country.name, country.code] }
  def country(code) = code.is_a?(String) ? @countries[code] : nil
end
