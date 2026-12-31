require "test_helper"
require "tmpdir"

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

  test "exact current same-language label selects one attested native spelling without guessing" do
    claims = { "P1559" => [native_claim("架空人"), native_claim("架空仁")] }
    entity = { "id" => identity.id, "claims" => claims,
      "labels" => { "ja" => { "language" => "ja", "value" => "架空仁" } } }
    result = CatalogPersonIdentityFacts.from(entity, identity: identity)
    assert_equal({ "property" => "P1559", "selection" => "label", "language" => "ja", "text" => "架空仁" }, result.fetch("native_name"))
    assert CatalogPersonIdentityFacts.valid?(result)
    wrong = entity.deep_dup
    wrong["labels"]["ja"]["value"] = "Otro nombre"
    assert_empty CatalogPersonIdentityFacts.from(wrong, identity: identity)
    wrong["labels"]["ja"] = { "language" => "en", "value" => "架空人" }
    assert_empty CatalogPersonIdentityFacts.from(wrong, identity: identity)
    mixed = entity.merge("claims" => { "P1559" => [native_claim("架空仁"), native_claim("Other", language: "en")] })
    assert_empty CatalogPersonIdentityFacts.from(mixed, identity: identity)
    historical = entity.merge("claims" => { "P1559" => [native_claim("架空人"), native_claim("架空仁", qualifiers: { "P582" => [] })] })
    assert_empty CatalogPersonIdentityFacts.from(historical, identity: identity)
    direct = entity.merge("claims" => { "P1559" => [native_claim("架空人", rank: "preferred"), native_claim("架空仁")] })
    assert_equal "架空人", CatalogPersonIdentityFacts.from(direct, identity: identity).dig("native_name", "text")
  end

  test "a missing label response does not make an unresolved variant fresh for ninety days" do
    entity = { "id" => identity.id, "claims" => { "P1559" => [native_claim("架空人"), native_claim("架空仁")] } }
    Dir.mktmpdir do |root|
      profile = CatalogPersonProfile.new(identity, root: Pathname.new(root))
      old = { "descriptions" => { "es" => "Directora" }, "biographies" => {}, "biography_checked_at" => Time.current.to_i, "identity_facts" => {}, "identity_facts_checked_at" => Time.current.to_i }
      assert profile.store(old)
      assert profile.native_label_due?
      assert_equal 2, profile.enrichment_priority
      facts = CatalogPersonIdentityFacts.from(entity, identity: identity)
      refute CatalogPersonIdentityFacts.read(entity, identity: identity).native_label_complete
      assert profile.store(profile.with_identity_facts(profile.details, facts, native_label_complete: false))
      assert profile.native_label_due?
      assert_equal "Directora", profile.description(locale: "es")
      [nil, "", {}, { "language" => "ja", "value" => nil }, { "language" => "ja", "value" => " " }, { "language" => "ja", "value" => "abc\u202Edef" }, { "language" => "ja", "value" => "a" * 121 }].each do |label|
        entity["labels"] = { "ja" => label }
        refute CatalogPersonIdentityFacts.read(entity, identity: identity).native_label_complete
      end
      entity["labels"] = { "ja" => { "language" => "ja", "value" => "別人" } }
      assert CatalogPersonIdentityFacts.read(entity, identity: identity).native_label_complete
      assert_empty CatalogPersonIdentityFacts.read(entity, identity: identity).facts
      entity["labels"] = {}
      assert CatalogPersonIdentityFacts.read(entity, identity: identity).native_label_complete
      assert profile.store(profile.with_identity_facts(profile.details, facts, native_label_complete: true))
      refute profile.native_label_due?
      assert_nil profile.enrichment_priority
      assert_nil profile.native_name
    end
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
  test "negative cache date offsets are rejected despite Ruby Gregorian reverse-date syntax" do
    valid = facts("P569" => [time_claim("P569", "+1912-01-01T00:00:00Z")])
    assert CatalogPersonIdentityFacts.valid?(valid)
    invalid = valid.deep_dup
    invalid["life_dates"]["birth"]["month"] = -1
    invalid["life_dates"]["birth"]["day"] = -1
    assert_not CatalogPersonIdentityFacts.valid?(invalid)
    Dir.mktmpdir do |directory|
      root = Pathname.new(directory)
      profile = CatalogPersonProfile.new(identity, root: root)
      assert profile.store({ "identity_facts" => valid, "identity_facts_checked_at" => Time.current.to_i })
      path = root.join(identity.id, "profile.json")
      corrupted = JSON.parse(path.read).merge("identity_facts" => invalid)
      path.write(corrupted.to_json)
      assert_empty profile.details
      assert_nil profile.life_date(event: :birth)
    end
  end

  def citizenship(qid, rank: "normal", qualifiers: {})
    { "rank" => rank, "qualifiers" => qualifiers, "mainsnak" => { "property" => "P27", "snaktype" => "value", "datatype" => "wikibase-item",
      "datavalue" => { "type" => "wikibase-entityid", "value" => { "id" => qid, "entity-type" => "item" } } } }
  end

  def country(qid, code, rank: "normal", label: "Country fixture")
    { "id" => qid, "labels" => { "es" => { "value" => label } }, "claims" => { "P297" => [{ "rank" => rank, "mainsnak" => {
      "property" => "P297", "snaktype" => "value", "datatype" => "external-id", "datavalue" => { "type" => "string", "value" => code }
    } }] } }
  end

  test "dual current public citizenship claims retain both, historical and unsupported are omitted" do
    verified = facts("P27" => [citizenship("Q10", rank: "preferred"), citizenship("Q20"), citizenship("Q30", qualifiers: { "P582" => [] }), citizenship("Q40", rank: "deprecated")])
    assert_equal %w[Q10 Q20], verified.fetch("citizenship_qids")
    assert CatalogPersonIdentityFacts.valid?(verified)
    started = time_claim("P580", "+1999-01-01T00:00:00Z").fetch("mainsnak")
    future = time_claim("P580", "+9999-01-01T00:00:00Z").fetch("mainsnak")
    actual = facts("P27" => [citizenship("Q10"), citizenship("Q20", qualifiers: { "P580" => [started] }),
      citizenship("Q30", qualifiers: { "P580" => [future] }), citizenship("Q40", qualifiers: { "P580" => [started], "P582" => [] }), citizenship("Q50", qualifiers: { "P580" => [started.merge("datavalue" => "malformed")] }), { "rank" => "unknown" }])
    assert_equal %w[Q10 Q20], actual.fetch("citizenship_qids")
    assert_empty facts("P27" => 5.times.map { |index| citizenship("Q#{index + 100}") })
    first = CatalogPersonIdentityFacts.flag_from(country("Q10", "JP"), qid: "Q10")
    assert_equal({ "qid" => "Q10", "code" => "JP", "names" => { "es" => "Country fixture" }, "property" => "P297", "relation" => "P27" }, first)
    assert CatalogPersonIdentityFacts.valid_flag?(first)
    assert_nil CatalogPersonIdentityFacts.flag_from(country("Q10", "JP"), qid: "Q20")
    assert_nil CatalogPersonIdentityFacts.flag_from(country("Q10", "ZZ"), qid: "Q10")
    assert_nil CatalogPersonIdentityFacts.flag_from(country("Q10", "jp"), qid: "Q10")
    conflicting = country("Q10", "JP")
    conflicting["claims"]["P297"] += country("Q10", "AR").dig("claims", "P297")
    assert_nil CatalogPersonIdentityFacts.flag_from(conflicting, qid: "Q10")
    assert_nil CatalogPersonIdentityFacts.flag_from(country("Q10", "JP", rank: "deprecated"), qid: "Q10")
    assert_equal 249, CatalogPersonIdentityFacts::ISO_ALPHA2.uniq.size
  end

  test "partial country responses update independent evidence and explicit missing removes stale facts" do
    Dir.mktmpdir do |root|
      profile = CatalogPersonProfile.new(identity, root: Pathname.new(root))
      original = profile.with_identity_facts({ "descriptions" => { "es" => "Directora" } }, { "citizenship_qids" => %w[Q10 Q20 Q30] })
      original = profile.with_citizenship_flags(original, {
        "Q10" => country("Q10", "JP", label: "Anterior A"),
        "Q20" => country("Q20", "AR", label: "Anterior B"),
        "Q30" => country("Q30", "US", label: "Anterior C")
      })
      changed = profile.with_citizenship_flags(original, {
        "Q10" => { "id" => "Q10", "missing" => "" },
        "Q20" => country("Q20", "AR", label: "Actual B")
      })
      assert profile.store(changed)
      assert_equal ["Actual B", "Anterior C"], profile.citizenships(locale: "es")
      assert_equal %w[AR US], profile.citizenship_flags.pluck("code")
      assert profile.citizenship_flag_due?
      assert_equal "Directora", profile.description(locale: "es")
      completed = profile.with_citizenship_flags(profile.details, {
        "Q10" => { "id" => "Q10", "missing" => "" },
        "Q20" => country("Q20", "AR", label: "Actual B"),
        "Q30" => country("Q30", "US", label: "Actual C")
      })
      assert profile.store(completed)
      assert_equal ["Actual B", "Actual C"], profile.citizenships(locale: "es")
      refute profile.citizenship_flag_due?
    end
  end

end
