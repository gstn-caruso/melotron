require "test_helper"

class ExternalWorkDiscoveriesTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  Contract = MelotronCodexSaga::ScreenResearchProtocol
  SEED = "tt1000001"
  Model = Struct.new(:result, :calls) do
    def enabled? = true
    def allows?(reference) = reference == "movie:#{ExternalWorkDiscoveriesTest::SEED}"
    def generate(reference:)
      calls << reference
      result || raise(MelotronCodexSaga::Unavailable)
    end
  end

  test "movie detail shows up to five varied external discoveries, hides library including hidden works and never enqueues on GET or Like" do
    source = MediaSource.new
    profile = Profile.create!(name: "Fixture")
    movie = item(source, "Seed film", SEED)
    movie.create_imdb_title_match!(imdb_id: SEED, media_identity: movie.imdb_identity)
    model = Model.new(packet, [])
    input = ScreenResearchInput.new(movie)
    assert_equal "movie:#{SEED}", input.reference
    assert PublicWorkResearch.refresh(kind: "movie", seed_id: SEED, signature: input.signature, model: model)
    assert_nil PublicWorkResearch.refresh(kind: "movie", seed_id: SEED, signature: input.signature, model: model)
    post sign_in_path, params: { profile_id: profile.id }
    assert_no_enqueued_jobs(only: RefreshScreenResearchJob) { get media_item_path(movie), headers: { "Accept-Language" => "es" } }
    assert_response :success
    assert_select "[data-external-discovery-id]", count: 5
    assert_select ".external-work-discoveries h3", text: "Documentary"
    assert_select ".external-discovery-reason", text: /banda sonora/
    assert_select ".external-work-discoveries a[href=?]", "https://www.youtube.com/watch?v=abcdefghijk"
    assert_select ".external-work-discoveries a[href*='reproducir']", count: 0
    assert_equal 1, model.calls.size
    assert_equal 1, MediaItem.count

    hidden = item(source, "Different local title", nil)
    hidden.record_catalog_metadata("public_identity", {"kind"=>"movie", "provider"=>"wikidata", "qid"=>"Q2",
      "imdb_id"=>"tt1000002", "entity_url"=>"https://www.wikidata.org/wiki/Q2",
      "fingerprint"=>CatalogPublicIdentity.fingerprint(hidden), "evidence"=>"exact_title_year_type"}, input_id:"Q2")
    assert_equal "tt1000002", CatalogPublicIdentity.imdb_reference(hidden.reload)
    assert_equal "movie:tt1000002", CatalogResearchSeed.for(hidden).reference
    get media_item_path(movie)
    assert_select "#local-discovery-title", count: 1
    assert_select "section[aria-labelledby='local-discovery-title'] [data-external-discovery-id='imdb:tt1000002']", count: 1 do
      assert_select "a[href=?]", media_item_path(hidden)
    end
    assert_select "section[aria-labelledby='external-discovery-title'] [data-external-discovery-id='imdb:tt1000002']", count: 0
    profile.media_activities.create!(media_item: hidden, movie_hidden: true)
    assert_no_enqueued_jobs(only: RefreshScreenResearchJob) do
      patch movie_preference_path(movie), params: { operation: "like", profile_id: profile.id }, as: :json
      get media_item_path(movie)
    end
    assert_select "[data-external-discovery-id='imdb:tt1000002']", count: 0
    assert_select "[data-external-discovery-id]", count: 4
    assert_equal 1, model.calls.size

    hidden.update!(available: false)
    get media_item_path(movie)
    assert_select "[data-external-discovery-id='imdb:tt1000002']", count: 0
    assert_select "[data-external-discovery-id]", count: 4
  end

  test "external soundtrack distinguishes homonymous albums and excludes exact owned embedded group identity" do
    source=MediaSource.new
    profile=Profile.create!(name:"Fixture")
    movie=item(source,"Seed film",SEED)
    movie.create_imdb_title_match!(imdb_id:SEED,media_identity:movie.imdb_identity)
    model=Model.new(packet,[])
    assert PublicWorkResearch.refresh(kind:"movie",seed_id:SEED,model:model)
    group="11111111-aaaa-aaaa-aaaa-111111111111"
    other="22222222-aaaa-aaaa-aaaa-222222222222"
    homonym=MediaCollection.create!(source_key:source.key,kind:"album",title:"Soundtrack",artist:"Other",relative_path:"other",category:"Música",search_text:"soundtrack",scan_token:"fixture")
    homonym.record_catalog_metadata("embedded",{"release_group_id"=>other})
    post sign_in_path,params:{profile_id:profile.id}
    get media_item_path(movie)
    assert_select "section[aria-labelledby=external-discovery-title] [data-external-discovery-id='musicbrainz_release_group:#{group}']",count:1
    local=MediaCollection.create!(source_key:source.key,kind:"album",title:"Local alias",artist:"Artist",relative_path:"local",category:"Música",search_text:"local alias",scan_token:"fixture")
    local.record_catalog_metadata("embedded",{"release_group_id"=>group})
    assert_no_enqueued_jobs do
      get media_item_path(movie)
      assert_select "section[aria-labelledby=external-discovery-title] [data-external-discovery-id='musicbrainz_release_group:#{group}']",count:0
      assert_select "section[aria-labelledby=local-discovery-title] [data-external-discovery-id='musicbrainz_release_group:#{group}']",count:1
    end
    local.update!(available:false)
    get media_item_path(movie)
    assert_select "[data-external-discovery-id='musicbrainz_release_group:#{group}']",count:0
    assert_equal [SEED].map { |id| "movie:#{id}" },model.calls
  end

  test "research tied to canonical identity and material source signature, not title guessing or checked_at" do
    source = MediaSource.new
    movie = item(source, "Seed film", SEED)
    assert_nil ScreenResearchInput.new(movie).reference
    movie.create_imdb_title_match!(imdb_id: SEED, media_identity: movie.imdb_identity)
    movie.reload
    data = { "url" => "https://www.wikidata.org/wiki/Q1", "imdb_id" => SEED, "tags" => ["first"] }
    movie.record_catalog_metadata("wikidata", data, input_id: SEED)
    initial = ScreenResearchInput.new(movie).signature
    model = Model.new(packet, [])
    assert PublicWorkResearch.refresh(kind: "movie", seed_id: SEED, signature: initial, model: model)
    travel 1.day do
      movie.record_catalog_metadata("wikidata", data, input_id: SEED)
      assert_equal initial, ScreenResearchInput.new(movie).signature
      movie.record_catalog_metadata("wikidata", data.merge("tags" => ["second"]), input_id: SEED)
      changed = ScreenResearchInput.new(movie).signature
      refute_equal initial, changed
      model.result = nil
      refute PublicWorkResearch.refresh(kind: "movie", seed_id: SEED, signature: changed, model: model)
      assert_equal packet, PublicWorkResearch.find_by!(seed_kind: "movie", seed_id: SEED).publication
      assert_nil PublicWorkResearch.refresh(kind: "movie", seed_id: SEED, signature: changed, model: model)
    end
    assert_equal 2, model.calls.size
  end

  test "metadata notification only schedules the verified explicit pilot when evidence changed" do
    previous = ENV["MELOTRON_SCREEN_RESEARCH_PILOT"]
    ENV["MELOTRON_SCREEN_RESEARCH_PILOT"] = "movie:#{SEED}"
    source = MediaSource.new
    movie = item(source, "Seed film", SEED)
    model = Model.new(packet, [])
    assert_no_enqueued_jobs(only: RefreshScreenResearchJob) { ScreenResearchRequests.notify_source(source.key, kind: "movie", model: model) }
    movie.create_imdb_title_match!(imdb_id: SEED, media_identity: movie.imdb_identity)
    assert_enqueued_with(job: RefreshScreenResearchJob, args: [source.key, "movie:#{SEED}"]) do
      ScreenResearchRequests.notify_source(source.key, kind: "movie", model: model)
    end
    signature = ScreenResearchInput.new(movie.reload).signature
    assert PublicWorkResearch.refresh(kind: "movie", seed_id: SEED, model: model, signature: signature)
    assert_no_enqueued_jobs(only: RefreshScreenResearchJob) { ScreenResearchRequests.notify_source(source.key, kind: "movie", model: model) }
    movie.record_catalog_metadata("wikidata", { "url" => "https://www.wikidata.org/wiki/Q1", "imdb_id" => SEED, "tags" => ["New fact"] }, input_id: SEED)
    assert_enqueued_with(job: RefreshScreenResearchJob, args: [source.key, "movie:#{SEED}"]) do
      ScreenResearchRequests.notify_source(source.key, kind: "movie", model: model)
    end
    assert_equal 1, model.calls.size
  ensure
    ENV["MELOTRON_SCREEN_RESEARCH_PILOT"] = previous
  end

  test "queued screen research cannot run for a replaced source" do
    source = MediaSource.new
    movie = item(source, "Seed film", SEED)
    movie.create_imdb_title_match!(imdb_id: SEED, media_identity: movie.imdb_identity)
    names = %w[MELOTRON_MEDIA_SOURCE MELOTRON_SCREEN_RESEARCH_ENABLED MELOTRON_SCREEN_RESEARCH_PILOT MELOTRON_SCREEN_RESEARCH_SOCKET]
    prior = ENV.to_h.slice(*names)
    Dir.mktmpdir do |root|
      ENV.update("MELOTRON_MEDIA_SOURCE" => root, "MELOTRON_SCREEN_RESEARCH_ENABLED" => "1",
        "MELOTRON_SCREEN_RESEARCH_PILOT" => "movie:#{SEED}", "MELOTRON_SCREEN_RESEARCH_SOCKET" => File.join(root, "absent.sock"))
      assert ScreenResearchModel.new.allows?("movie:#{SEED}")
      assert_not_equal source.key, MediaSource.new.key
      assert_no_difference "PublicWorkResearch.count" do
        RefreshScreenResearchJob.perform_now(source.key, "movie:#{SEED}")
      end
    ensure
      names.each { |name| ENV[name] = prior[name] }
    end
  end

  test "verified source identity is read from matching persisted metadata only and validated in result" do
    source = MediaSource.new
    movie = item(source, "Seed film", SEED)
    movie.create_imdb_title_match!(imdb_id: SEED, media_identity: movie.imdb_identity)
    input = ScreenResearchInput.new(movie.reload)
    assert_nil input.wikidata_qid
    movie.record_catalog_metadata("wikidata", {"url" => "https://www.wikidata.org/wiki/Q1", "imdb_id" => SEED}, input_id: SEED)
    input = ScreenResearchInput.new(movie.reload)
    assert_equal "Q1", input.wikidata_qid
    transport = Object.new
    calls = []
    reply = packet
    transport.define_singleton_method(:generate) { |envelope| calls << envelope; reply }
    model = ScreenResearchModel.new(path: "/nonexistent", enabled: true, pilot: [input.reference], transport: transport,
      source_key: source.key, expected_signature: input.signature)
    assert_equal packet, model.generate(reference: input.reference)
    assert_equal "Q1", calls.sole.fetch("wikidata_qid")
    movie.record_catalog_metadata("wikidata", {"url" => "https://evil.example/wiki/Q1", "imdb_id" => SEED}, input_id: SEED)
    assert_nil ScreenResearchInput.new(movie.reload).wikidata_qid
    assert_raises(MelotronCodexSaga::Unavailable) { model.generate(reference: input.reference) }
    assert_equal 1, calls.size
  end

  test "corrected current Wikidata identity suppresses old recommendations without deleting publication" do
    source = MediaSource.new
    profile = Profile.create!(name: "Fixture")
    film = item(source, "Seed film", SEED)
    film.create_imdb_title_match!(imdb_id: SEED, media_identity: film.imdb_identity)
    film.reload
    film.record_catalog_metadata("wikidata", {"url"=>"https://www.wikidata.org/wiki/Q1", "imdb_id"=>SEED}, input_id: SEED)
    seed = CatalogResearchSeed.for(film.reload)
    assert PublicWorkResearch.refresh(kind:"movie", seed_id:SEED, signature:seed.signature, model:Model.new(packet, []))
    post sign_in_path, params: { profile_id: profile.id }
    get media_item_path(film)
    assert_select "[data-external-discovery-id]", count: 5
    film.record_catalog_metadata("wikidata", {"url"=>"https://www.wikidata.org/wiki/Q8", "imdb_id"=>SEED}, input_id: SEED)
    get media_item_path(film)
    assert_select "[data-external-discovery-id]", count: 0
    assert_equal packet, PublicWorkResearch.sole.publication
  end

  private
  def item(source, title, imdb)
    MediaItem.create!(source_key: source.key, title: title, year: 2020, imdb_id: imdb, kind: "movie",
      relative_path: "#{title}.mp4", category: "Películas", search_text: MediaText.normalize(title), scan_token: "test",
      byte_size: 1, file_modified_at: Time.current)
  end

  def packet
    rows = [
      ["Q2", "movie", "Related film", "imdb:tt1000002", "director", "Q90", "Director"],
      ["Q3", "documentary", "Documentary", "imdb:tt1000003", "subject", "Q91", "History"],
      ["Q4", "music", "Soundtrack", "musicbrainz_release_group:11111111-aaaa-aaaa-aaaa-111111111111", "soundtrack", "Q4", "Soundtrack"],
      ["Q5", "web_video", "Video analysis", "youtube:abcdefghijk", "video_about", "Q5", "Video analysis"],
      ["Q6", "series", "Related series", "imdb:tt1000006", "subject", "Q91", "History"]
    ]
    { "seed_qid" => "Q1", "seed_title" => "Seed film", "recommendations" => rows.map do |qid, kind, title, canonical, relation, value, label|
      { "qid" => qid, "kind" => kind, "title" => title, "year" => nil, "canonical_id" => canonical,
        "source_url" => Contract.wiki_url(qid), "external_url" => Contract.external_url(kind, canonical),
        "evidence" => [{ "relation" => relation, "value_id" => value, "label" => label, "sources" => [Contract.wiki_url("Q1"), Contract.wiki_url(qid)] }] }
    end }
  end
end
