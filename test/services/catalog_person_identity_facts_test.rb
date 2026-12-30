require "test_helper"

class CatalogPersonIdentityFactsTest < ActiveSupport::TestCase
  def identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q123")

  def claim(property, datatype, value, rank: "normal", qualifiers: {}, snaktype: "value")
    { "rank" => rank, "qualifiers" => qualifiers, "mainsnak" => { "property" => property, "snaktype" => snaktype,
      "datatype" => datatype, "datavalue" => { "type" => datatype, "value" => value } } }
  end

  def native_claim(text, language: "ja", **options) = claim("P1559", "monolingualtext", { "language" => language, "text" => text }, **options)

  def time_claim(property, value, precision: 11, calendar: "Q1985727", before: 0, **options)
    claim(property, "time", { "time" => value, "precision" => precision, "timezone" => 0, "before" => before, "after" => 0,
      "calendarmodel" => "http://www.wikidata.org/entity/#{calendar}" }, **options)
  end

  def facts(claims = nil, qid: "Q123", **properties) = CatalogPersonIdentityFacts.from({ "id" => qid, "claims" => claims || properties }, identity: identity)

  test "exact current native claim and Gregorian dates preserve only stated precision" do
    result = facts("P1559" => [native_claim("架空人物", rank: "preferred"), native_claim("Other")],
      "P569" => [time_claim("P569", "+1912-03-23T00:00:00Z")],
      "P570" => [time_claim("P570", "+1999-07-00T00:00:00Z", precision: 10)])
    assert_equal({ "property" => "P1559", "language" => "ja", "text" => "架空人物" }, result.fetch("native_name"))
    assert_equal({ "property" => "P569", "calendar" => "Q1985727", "precision" => 11, "year" => 1912, "month" => 3, "day" => 23 }, result.dig("life_dates", "birth"))
    assert_equal({ "property" => "P570", "calendar" => "Q1985727", "precision" => 10, "year" => 1999, "month" => 7 }, result.dig("life_dates", "death"))
    assert CatalogPersonIdentityFacts.valid?(result)
    year = facts("P569" => [time_claim("P569", "+1912-01-01T00:00:00Z", precision: 9)])
    assert_equal({ "property" => "P569", "calendar" => "Q1985727", "precision" => 9, "year" => 1912 }, year.dig("life_dates", "birth"))
    assert_nil year.dig("life_dates", "death") # no guess about whether alive
    assert_nil facts({}, qid: "Q999")
  end

  test "ambiguous, historical, unknown or unrelated name evidence is not shown" do
    assert_empty facts("P1559" => [native_claim("First"), native_claim("Second")])
    assert_empty facts("P1559" => [native_claim("Historical", qualifiers: { "P582" => [] }, rank: "preferred"), native_claim("Normal")])
    assert_empty facts("P1559" => [native_claim("Ignored", rank: "deprecated")], "P1477" => [native_claim("Birth name")])
    assert_empty facts("P1559" => [native_claim("Unknown", rank: "preferred", snaktype: "somevalue"), native_claim("Normal")])
    assert_empty facts("P1559" => [native_claim("Injected\u202eText")])
  end

  test "ambiguous, imprecise, future, contradictory or non Gregorian dates are omitted" do
    assert_empty facts("P569" => [time_claim("P569", "+1912-02-30T00:00:00Z")])
    assert_empty facts("P569" => [time_claim("P569", "+1912-01-01T00:00:00Z", calendar: "Q1985786")])
    assert_empty facts("P569" => [time_claim("P569", "+1912-01-01T00:00:00Z", precision: 8)])
    assert_empty facts("P569" => [time_claim("P569", "+1912-01-01T00:00:00Z", before: 1)])
    assert_empty facts("P569" => [time_claim("P569", "+1912-01-01T00:00:00Z", qualifiers: { "P1480" => [] })])
    assert_empty facts("P569" => [time_claim("P569", "+9999-01-01T00:00:00Z")])
    assert_empty facts("P569" => [time_claim("P569", "+1912-01-01T00:00:00Z"), time_claim("P569", "+1912-01-02T00:00:00Z")])
    assert_empty facts("P569" => [time_claim("P569", "+1912-01-01T00:00:00Z")], "P570" => [time_claim("P570", "+1909-01-01T00:00:00Z")])
  end
end
