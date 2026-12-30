require "date"

# Exact, current public Wikidata claims, without inferring a native script or
# a date component that the provider did not establish. No name searching.
class CatalogPersonIdentityFacts
  CALENDAR = "Q1985727".freeze # Gregorian
  DATE_PROPERTIES = { "birth" => "P569", "death" => "P570" }.freeze
  LANGUAGE = /\A[a-z]{2,3}(?:-[a-z0-9]{1,8}){0,3}\z/
  TEMPORAL_QUALIFIERS = %w[P580 P582 P585 P1480 P1319 P1326].freeze

  def self.from(entity, identity:)
    return unless identity&.provider == "wikidata" && ScreenPersonIdentity.parse(identity.attributes) == identity &&
      entity.is_a?(Hash) && entity["id"] == identity.id && entity["claims"].is_a?(Hash) && !entity.key?("missing")
    new(entity.fetch("claims")).facts
  end

  def self.valid?(facts)
    return false unless facts.is_a?(Hash) && (facts.keys - %w[native_name life_dates]).empty?
    return false if facts.key?("native_name") && !native_name?(facts["native_name"])
    dates = facts.fetch("life_dates", {})
    dates.is_a?(Hash) && (dates.keys - DATE_PROPERTIES.keys).empty? && dates.all? { |event, date| date?(date, DATE_PROPERTIES.fetch(event)) } && consistent?(dates)
  end

  def self.native_name?(name)
    name.is_a?(Hash) && name.keys.sort == %w[language property text] && name["property"] == "P1559" &&
      name["language"].is_a?(String) && LANGUAGE.match?(name["language"]) && name["text"].is_a?(String) &&
      name["text"].present? && name["text"].length <= 120 && !name["text"].match?(/[<>\p{Cc}\p{Cf}]|https?:\/\//i)
  end

  def self.date?(date, property)
    return false unless date.is_a?(Hash) && date["property"] == property && date["calendar"] == CALENDAR &&
      date["precision"].is_a?(Integer) && date["year"].is_a?(Integer) && date["year"].between?(1, 9999)
    keys = %w[calendar precision property year]
    case date["precision"]
    when 9
      date.keys.sort == keys
    when 10
      date.keys.sort == (keys + ["month"]).sort && date["month"].is_a?(Integer) && date["month"].between?(1, 12)
    when 11
      date.keys.sort == (keys + %w[month day]).sort && date["month"].is_a?(Integer) && date["month"].between?(1, 12) &&
        date["day"].is_a?(Integer) && date["day"].between?(1, 31) && Date.valid_date?(date["year"], date["month"], date["day"], Date::GREGORIAN)
    else
      false
    end && first_possible(date) <= Date.current
  end

  def self.first_possible(date) = Date.new(date.fetch("year"), date.fetch("month", 1), date.fetch("day", 1), Date::GREGORIAN)

  def self.last_possible(date)
    return first_possible(date) if date.key?("day")
    Date.new(date.fetch("year"), date.fetch("month", 12), -1, Date::GREGORIAN)
  end

  def self.consistent?(dates)
    birth, death = dates.values_at("birth", "death")
    !birth || !death || first_possible(birth) <= last_possible(death)
  end

  def initialize(claims)
    @claims = claims
  end

  def facts
    name = unique("P1559", "monolingualtext") do |value|
      next unless value.is_a?(Hash)
      fact = { "property" => "P1559", "language" => value["language"], "text" => value["text"] }
      fact if self.class.native_name?(fact)
    end
    dates = DATE_PROPERTIES.filter_map do |event, property|
      date = unique(property, "time") { |value| date_fact(value, property) }
      [event, date] if date
    end.to_h
    dates = {} unless self.class.consistent?(dates)
    { "native_name" => name, "life_dates" => dates.presence }.compact
  end

  private

  def unique(property, datatype)
    raw = @claims.fetch(property, [])
    return unless raw.is_a?(Array) && raw.all? { |row| row.is_a?(Hash) && %w[preferred normal deprecated].include?(row["rank"]) }
    rows = raw.select { |row| %w[preferred normal].include?(row["rank"]) }
    rows = rows.select { |row| row["rank"] == "preferred" } if rows.any? { |row| row["rank"] == "preferred" }
    values = rows.map do |row|
      qualifiers = row.fetch("qualifiers", {})
      next unless qualifiers.is_a?(Hash) && (qualifiers.keys & TEMPORAL_QUALIFIERS).empty?
      snak = row["mainsnak"]
      next unless snak.is_a?(Hash) && snak["property"] == property && snak["snaktype"] == "value" && snak["datatype"] == datatype && snak["datavalue"].is_a?(Hash)
      next unless snak["datavalue"]["type"] == datatype
      yield snak["datavalue"]["value"]
    end.uniq
    values.first if values.one? && values.first
  end

  def date_fact(value, property)
    return unless value.is_a?(Hash) && value["precision"].is_a?(Integer) && [9, 10, 11].include?(value["precision"]) &&
      value.values_at("timezone", "before", "after").all? { |part| part.is_a?(Integer) && part.zero? } &&
      %W[http://www.wikidata.org/entity/#{CALENDAR} https://www.wikidata.org/entity/#{CALENDAR}].include?(value["calendarmodel"])
    match = value["time"].to_s.match(/\A\+(\d{4,11})-(\d{2})-(\d{2})T00:00:00Z\z/)
    return unless match
    year, month, day = match.captures.map(&:to_i)
    precision = value["precision"]
    date = { "property" => property, "calendar" => CALENDAR, "precision" => precision, "year" => year }
    date["month"] = month if precision >= 10
    date["day"] = day if precision == 11
    date if self.class.date?(date, property)
  end
end
