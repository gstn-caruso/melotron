require "date"

# Exact, current public Wikidata claims, without inferring a native script or
# a date component that the provider did not establish. No name searching.
class CatalogPersonIdentityFacts
  Read = Data.define(:facts, :native_label_complete)
  CALENDAR = "Q1985727".freeze # Gregorian
  DATE_PROPERTIES = { "birth" => "P569", "death" => "P570" }.freeze
  LANGUAGE = /\A[a-z]{2,3}(?:-[a-z0-9]{1,8}){0,3}\z/
  TEMPORAL_QUALIFIERS = %w[P580 P582 P585 P1480 P1319 P1326].freeze
  # ISO 3166-1 alpha-2 assignments, not a name→country mapping. The actual
  # choices still come exclusively from current P27 and each entity's P297.
  ISO_ALPHA2 = %w[
    AD AE AF AG AI AL AM AO AQ AR AS AT AU AW AX AZ BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR BS BT BV BW BY BZ
    CA CC CD CF CG CH CI CK CL CM CN CO CR CU CV CW CX CY CZ DE DJ DK DM DO DZ EC EE EG EH ER ES ET FI FJ FK FM FO FR
    GA GB GD GE GF GG GH GI GL GM GN GP GQ GR GS GT GU GW GY HK HM HN HR HT HU ID IE IL IM IN IO IQ IR IS IT JE JM JO JP
    KE KG KH KI KM KN KP KR KW KY KZ LA LB LC LI LK LR LS LT LU LV LY MA MC MD ME MF MG MH MK ML MM MN MO MP MQ MR MS MT MU MV MW MX MY MZ
    NA NC NE NF NG NI NL NO NP NR NU NZ OM PA PE PF PG PH PK PL PM PN PR PS PT PW PY QA RE RO RS RU RW SA SB SC SD SE SG SH SI SJ SK SL SM SN SO SR SS ST SV SX SY SZ
    TC TD TF TG TH TJ TK TL TM TN TO TR TT TV TW TZ UA UG UM US UY UZ VA VC VE VG VI VN VU WF WS YE YT ZA ZM ZW
  ].freeze

  MAX_CITIZENSHIPS = 4

  def self.qid?(value) = value.is_a?(String) && value.match?(/\AQ[1-9]\d{0,30}\z/)

  def self.flag_from(entity, qid:)
    return unless qid?(qid) && entity.is_a?(Hash) && entity["id"] == qid && !entity.key?("missing") && entity["claims"].is_a?(Hash)
    code = new(entity.fetch("claims")).country_code
    labels = %w[es en].filter_map do |language|
      label = entity["labels"].is_a?(Hash) ? entity["labels"][language] : nil
      value = label.is_a?(Hash) ? label["value"] : nil
      [language, value] if flag_name?(value)
    end.to_h
    flag = { "qid" => qid, "code" => code, "names" => labels, "property" => "P297", "relation" => "P27" }
    flag if valid_flag?(flag)
  end

  def self.flag_name?(value)
    value.is_a?(String) && value.present? && value.length <= 100 && !value.match?(/[<>\p{Cc}\p{Cf}]/)
  end

  def self.valid_flag?(flag)
    flag.is_a?(Hash) && flag.keys.sort == %w[code names property qid relation] && qid?(flag["qid"]) &&
      flag["property"] == "P297" && flag["relation"] == "P27" && ISO_ALPHA2.include?(flag["code"]) &&
      flag["names"].is_a?(Hash) && flag["names"].any? && (flag["names"].keys - %w[es en]).empty? && flag["names"].values.all? { |name| flag_name?(name) }
  end

  def self.from(entity, identity:) = read(entity, identity: identity)&.facts

  def self.read(entity, identity:)
    return unless identity&.provider == "wikidata" && ScreenPersonIdentity.parse(identity.attributes) == identity &&
      entity.is_a?(Hash) && entity["id"] == identity.id && entity["claims"].is_a?(Hash) && !entity.key?("missing")
    new(entity.fetch("claims")).read(labels: entity["labels"])
  end

  def self.valid?(facts)
    return false unless facts.is_a?(Hash) && (facts.keys - %w[native_name life_dates citizenship_qids]).empty?
    return false if facts.key?("native_name") && !native_name?(facts["native_name"])
    if facts.key?("citizenship_qids")
      ids = facts["citizenship_qids"]
      return false unless ids.is_a?(Array) && ids.size.between?(1, MAX_CITIZENSHIPS) && ids.uniq == ids && ids.all? { |id| qid?(id) }
    end
    dates = facts.fetch("life_dates", {})
    dates.is_a?(Hash) && (dates.keys - DATE_PROPERTIES.keys).empty? && dates.all? { |event, date| date?(date, DATE_PROPERTIES.fetch(event)) } && consistent?(dates)
  end

  def self.native_name?(name)
    name.is_a?(Hash) && (name.keys.sort == %w[language property text] || (name.keys.sort == %w[language property selection text] && name["selection"] == "label")) && name["property"] == "P1559" &&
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

  def native_candidates
    values("P1559", "monolingualtext", value_type: "monolingualtext").map do |value|
      next unless value.is_a?(Hash)
      fact = { "property" => "P1559", "language" => value["language"], "text" => value["text"] }
      fact if self.class.native_name?(fact)
    end.uniq
  end

  def native_label_complete?(labels, candidates)
    language = native_variant_language(candidates)
    return true unless language
    return false unless labels.is_a?(Hash)
    return true unless labels.key?(language)
    label = labels[language]
    label.is_a?(Hash) && label["language"] == language && self.class.native_name?({ "property" => "P1559", "language" => language, "text" => label["value"] })
  end

  def native_variant_language(candidates)
    candidates.first.fetch("language") if candidates.size > 1 && candidates.none?(&:nil?) && candidates.pluck("language").uniq.one?
  end

  def native_name(labels, candidates)
    return candidates.first if candidates.size == 1
    language = native_variant_language(candidates)
    return unless language && labels.is_a?(Hash)
    label = labels[language]
    return unless label.is_a?(Hash) && label["language"] == language
    match = candidates.find { |candidate| candidate["text"] == label["value"] }
    match&.merge("selection" => "label")
  end

  private :native_candidates, :native_label_complete?, :native_variant_language, :native_name

  def read(labels: nil)
    candidates = native_candidates
    name = native_name(labels, candidates)
    dates = DATE_PROPERTIES.filter_map do |event, property|
      date = unique(property, "time") { |value| date_fact(value, property) }
      [event, date] if date
    end.to_h
    dates = {} unless self.class.consistent?(dates)
    facts = { "native_name" => name, "life_dates" => dates.presence, "citizenship_qids" => citizenship_qids.presence }.compact
    Read.new(facts: facts, native_label_complete: native_label_complete?(labels, candidates))
  end

  def citizenship_qids
    # Citizenship is nonexclusive: multiple verified current statements are
    # all shown. Ended/historical, uncertain, unknown and deprecated claims
    # cannot establish a flag. Avoid choosing a misleading arbitrary subset.
    ids = values("P27", "wikibase-item", value_type: "wikibase-entityid", best_rank: false).filter_map do |value|
      value["id"] if value.is_a?(Hash) && value["entity-type"] == "item" && self.class.qid?(value["id"])
    end.uniq.sort
    ids.size <= MAX_CITIZENSHIPS ? ids : []
  end

  def country_code
    unique("P297", %w[external-id string], value_type: "string") { |code| code if self.class::ISO_ALPHA2.include?(code) }
  end

  private

  def unique(property, datatype, value_type: datatype)
    found = values(property, datatype, value_type: value_type).map { |value| yield value if value }.uniq
    found.first if found.one? && found.first
  end

  def values(property, datatype, value_type:, best_rank: true)
    raw = @claims.fetch(property, [])
    return [] unless raw.is_a?(Array)
    valid_rows = raw.select { |row| row.is_a?(Hash) && %w[preferred normal deprecated].include?(row["rank"]) }
    return [] if best_rank && valid_rows.size != raw.size
    rows = valid_rows.select { |row| %w[preferred normal].include?(row["rank"]) }
    if best_rank && rows.any? { |row| row["rank"] == "preferred" }
      rows = rows.select { |row| row["rank"] == "preferred" }
    end
    rows.map do |row|
      qualifiers = row.fetch("qualifiers", {})
      next unless current_qualifiers?(qualifiers, property: property)
      snak = row["mainsnak"]
      next unless snak.is_a?(Hash) && snak["property"] == property && snak["snaktype"] == "value" && Array(datatype).include?(snak["datatype"]) && snak["datavalue"].is_a?(Hash)
      next unless snak["datavalue"]["type"] == value_type
      snak["datavalue"]["value"]
    end
  end

  def current_qualifiers?(qualifiers, property:)
    return false unless qualifiers.is_a?(Hash)
    temporal = qualifiers.keys & TEMPORAL_QUALIFIERS
    return true if temporal.empty?
    # A citizenship with a confirmed past start and no end is still current.
    # Other time-qualified or uncertain claims do not establish current status.
    return false unless property == "P27" && temporal == ["P580"]
    starts = qualifiers["P580"]
    return false unless starts.is_a?(Array) && starts.one?
    snak = starts.first
    return false unless snak.is_a?(Hash) && snak["property"] == "P580" && snak["datatype"] == "time" &&
      snak["snaktype"] == "value" && snak["datavalue"].is_a?(Hash) && snak.dig("datavalue", "type") == "time"
    date = date_fact(snak.dig("datavalue", "value"), "P580")
    date && self.class.last_possible(date) <= Date.current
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
