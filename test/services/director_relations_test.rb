require "test_helper"
require "tmpdir"

class DirectorRelationsTest < ActionDispatch::IntegrationTest
  setup do
    @original = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    @identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q100")
    @seed = film("Seed", "tt1111111", ["Q100"], tags: ["Memory"])
    @good = film("Other perspective", "tt2222222", ["Q200"], tags: ["Memory"])
    @codirected = film("Co-directed", "tt3333333", ["Q200", "Q100"], tags: ["Memory"])
    @unrelated = film("Unrelated", "tt4444444", ["Q300"], tags: ["Nature"])
    @profile = Profile.create!(name: "Fixture profile")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  teardown do
    FileUtils.rm_rf(@root)
    ENV["MELOTRON_MEDIA_SOURCE"] = @original
  end

  test "bounded verified evidence and selection is persisted and rendered without a model call on GET" do
    input = DirectorRelationsInput.new(source: @source, identity: @identity)
    assert_equal ["tt2222222"], input.candidates.pluck("id")
    fake = Object.new
    calls = []
    fake.define_singleton_method(:allows?) { |identity| identity.id == "Q100" }
    fake.define_singleton_method(:generate) do |inventory|
      calls << inventory
      { "selections" => [{ "id" => "tt2222222", "evidence" => [0] }] }
    end
    assert DirectorRelationPlan.refresh(source: @source, identity: @identity, model: fake)
    refute DirectorRelationPlan.refresh(source: @source, identity: @identity, model: fake)
    assert_equal 1, calls.size
    get catalog_person_path(provider: "wikidata", id: "Q100")
    assert_response :success
    assert_select "#person-director-title"
    assert_select "#director-local-related a[href=?]", media_item_path(@good)
    assert_select "#director-local-related a[href=?]", media_item_path(@codirected), count: 0
    assert_equal 1, calls.size
    ProfileMoviePreferences.new(@profile).update!(@good, "hide")
    get catalog_person_path(provider: "wikidata", id: "Q100")
    assert_select "#director-local-related", count: 0
  end

  test "malformed or unlisted selection fails closed and is never retried automatically" do
    fake = Object.new
    calls = 0
    fake.define_singleton_method(:allows?) { |_| true }
    fake.define_singleton_method(:generate) do |_|
      calls += 1
      { "selections" => [{ "id" => "tt3333333", "evidence" => [0] }] }
    end
    refute DirectorRelationPlan.refresh(source: @source, identity: @identity, model: fake)
    refute DirectorRelationPlan.refresh(source: @source, identity: @identity, model: fake)
    assert_equal 1, calls
    assert_equal "failed", DirectorRelationPlan.last.state
  end

  test "a candidate becoming co-directed while selection is running cannot be published" do
    good = @good
    fake = Object.new
    fake.define_singleton_method(:allows?) { |_| true }
    fake.define_singleton_method(:generate) do |_|
      good.store_manual_metadata!("credits" => { "director" => [
        { "name" => "Seed", "person" => { "provider" => "wikidata", "id" => "Q100" } }
      ] })
      { "selections" => [{ "id" => "tt2222222", "evidence" => [0] }] }
    end
    refute DirectorRelationPlan.refresh(source: @source, identity: @identity, model: fake)
    assert_equal "idle", DirectorRelationPlan.last.state
    assert_nil DirectorRelationPlan.last.publication
    get catalog_person_path(provider: "wikidata", id: "Q100")
    assert_select "#director-local-related", count: 0
  end

  test "public dossier displays external own filmography separately, never duplicates a local or co-directed work" do
    own = public_work("Q1001", "tt5555555", ["Q100"], "External own")
    own_local = public_work("Q1002", "tt1111111", ["Q100"], "Already local own")
    other = public_work("Q1003", "tt6666666", ["Q200"], "External recommendation", related: true)
    related_local = public_work("Q1004", "tt2222222", ["Q200"], "Already local related", related: true)
    result = { "director" => "Q100", "filmography" => [own, own_local], "truncated" => false,
      "recommendations" => [other, related_local] }
    fake = Object.new
    fake.define_singleton_method(:enabled?) { true }
    fake.define_singleton_method(:allows?) { |reference| reference == "director:Q100" }
    fake.define_singleton_method(:generate) { |reference:| result }
    assert PublicWorkResearch.refresh(kind: "director", seed_id: "Q100", model: fake, signature: "fixture")
    get catalog_person_path(provider: "wikidata", id: "Q100")
    assert_response :success
    assert_select "#director-external-filmography [data-external-discovery-id=tt5555555]"
    assert_select "#director-external-filmography [data-external-discovery-id=tt1111111]", count: 0
    assert_select "#director-external-related [data-external-discovery-id=tt6666666]"
    assert_select "#director-external-related [data-external-discovery-id=tt2222222]", count: 0
    assert_select "#director-local-related a[href=?]", media_item_path(@good)
    ProfileMoviePreferences.new(@profile).update!(@good, "hide")
    get catalog_person_path(provider: "wikidata", id: "Q100")
    assert_select "#director-local-related", count: 0
    assert_select "#director-external-related [data-external-discovery-id=tt2222222]", count: 0
    invalid = result.merge("recommendations" => [public_work("Q1005", "tt3333333", ["Q100", "Q200"], "Co-directed", related: true)])
    assert_raises(MelotronCodexSaga::Unavailable) do
      MelotronCodexSaga::DirectorResearchProtocol.validate_result({ "reference" => "director:Q100" }, invalid)
    end
  end

  test "known no-turn failure is terminal for the director without blocking general research; unknown transport blocks" do
    fake = Object.new
    fake.define_singleton_method(:allows?) { |_| true }
    fake.define_singleton_method(:generate) do |_|
      raise MelotronCodexSaga::EntityResearchFailure.new({ "turn_started" => false, "tokens" => nil }, uncertain: false)
    end
    refute DirectorRelationPlan.refresh(source: @source, identity: @identity, model: fake)
    refute DirectorRelationPlan.last.blocking_failure?
    refute DirectorRelationPlan.refresh(source: @source, identity: @identity, model: fake)
    refute CatalogResearchSchedule.new(source: @source).send(:blocked?)

    DirectorRelationPlan.last.update!(state: "idle", attempted_at: nil)
    fake.define_singleton_method(:generate) { |_| raise MelotronCodexSaga::Unavailable }
    refute DirectorRelationPlan.refresh(source: @source, identity: @identity, model: fake)
    assert DirectorRelationPlan.last.blocking_failure?
    assert CatalogResearchSchedule.new(source: @source).send(:blocked?)
  end

  test "GET reads selected IDs and director evidence without materializing irrelevant catalogue records" do
    fake = Object.new
    fake.define_singleton_method(:allows?) { |_| true }
    fake.define_singleton_method(:generate) { |_| { "selections" => [{ "id" => "tt2222222", "evidence" => [0] }] } }
    assert DirectorRelationPlan.refresh(source: @source, identity: @identity, model: fake)
    other = public_work("Q1003", "tt6666666", ["Q200"], "External recommendation", related: true)
    PublicWorkResearch.create!(seed_kind: "director", seed_id: "Q100", state: "completed", published_at: Time.current,
      result: { "director" => "Q100", "filmography" => [], "truncated" => false, "recommendations" => [other] })
    measurement = -> do
      loaded = 0
      queries = []
      instantiate = ->(*args) { payload = args.last; loaded += payload[:record_count] if %w[Movie MediaItem Series CatalogGroup].include?(payload[:class_name]) }
      sql = ->(*args) { payload = args.last; queries << payload[:sql] unless payload[:cached] || payload[:name] == "SCHEMA" }
      ActiveSupport::Notifications.subscribed(instantiate, "instantiation.active_record") do
        ActiveSupport::Notifications.subscribed(sql, "sql.active_record") do
          get catalog_person_path(provider: "wikidata", id: "Q100")
        end
      end
      assert_response :success
      assert_select "#director-local-related a[href=?]", media_item_path(@good)
      assert_select "#director-external-related [data-external-discovery-id=tt6666666]"
      [loaded, queries.size]
    end
    baseline = measurement.call
    Movie.insert_all!(200.times.map do |i|
      { source_key: @source.key, title: "Irrelevant #{i}", kind: "movie", category: "Movies", search_text: "irrelevant #{i}",
        relative_path: "Movies/Irrelevant #{i}.mkv", byte_size: 1, file_modified_at: Time.current, scan_token: "test" }
    end)
    after = measurement.call
    assert_operator after[0], :<=, baseline[0] + 10
    assert_operator after[1], :<=, baseline[1] + 10
  end

  private

  def public_work(qid, id, directors, title, related: false)
    row = { "qid" => qid, "id" => id, "kind" => "movie", "title" => title, "year" => 1990,
      "directors" => directors.map { |director| { "provider" => "wikidata", "id" => director } } }
    row["facts"] = [{ "type" => "tag", "value" => "Memory", "qid" => "Q900" }] if related
    row
  end

  def film(title, imdb_id, directors, tags:)
    entry = Movie.create!(source_key: @source.key, category: "Movies", title: title, original_title: title,
      relative_path: "Movies/#{title}.mkv", search_text: title.downcase, byte_size: 1,
      file_modified_at: Time.current, scan_token: "test")
    entry.imdb_match_decisions.create!(imdb_id: imdb_id, status: "confirmed", media_identity: entry.imdb_match_identity)
    entry.record_catalog_metadata("wikidata", { "imdb_id" => imdb_id, "tags" => tags,
      "credits" => { "director" => directors.map { |id| { "name" => "Person #{id}", "person" => { "provider" => "wikidata", "id" => id } } } } }, input_id: imdb_id)
    entry
  end
end
