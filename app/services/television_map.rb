# Vendored Natural Earth geometry; no tiles, geocoding or remote lookup.
class TelevisionMap
  Country = Data.define(:code, :labels, :path, :point) do
    def name(locale = I18n.locale) = labels.fetch(locale.to_s, labels.fetch("en"))
  end

  def initialize(rows: JSON.parse(Rails.root.join("config/tv/world.json").read))
    @features = rows.map do |row|
      Country.new(code: row["code"], labels: row.slice("es", "en").freeze, path: row["path"], point: row["point"])
    end.freeze
    @countries = @features.select(&:code).index_by(&:code).freeze
  end

  attr_reader :features

  def countries = @countries.values.sort_by { |country| MediaText.normalize(country.name) }

  def country(code) = code.is_a?(String) ? @countries[code] : nil
end
