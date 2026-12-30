require "test_helper"
require "tmpdir"

class MusicRecommendationFeedTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  SEED = "11111111-aaaa-aaaa-aaaa-111111111111"
  ARTIST = "22222222-aaaa-aaaa-aaaa-222222222222"
  TRACK = "33333333-aaaa-aaaa-aaaa-333333333333"
  Contract = MelotronCodexSaga::MusicResearchProtocol
  Model = Struct.new(:result, :calls, :enabled) do
    def enabled? = enabled
    def allows?(id) = id == MusicRecommendationFeedTest::SEED
    def generate(artist_id:)
      calls << artist_id
      raise MelotronCodexSaga::Unavailable if result.nil?
      result
    end
  end

  test "public research is persisted once and the route privately explains the local seed without invoking an agent" do
    with_source do |source|
      owner = Profile.create!(name: "Owner", avatar: "astronaut", accent_color: "#977bbf")
      other = Profile.create!(name: "Other", avatar: "astronaut", accent_color: "#977bbf")
      local = track(source, "A seed track", "Seed Artist", SEED)
      owner.media_activities.create!(media_item: local, favorite: true, played_at: Time.current)
      model = Model.new(publication, [], true)
      assert PublicWorkResearch.refresh(kind: "artist", seed_id: SEED, model: model)
      assert_nil PublicWorkResearch.refresh(kind: "artist", seed_id: SEED, model: model)
      assert_equal [SEED], model.calls
      assert_equal 1, PublicWorkResearch.count

      post sign_in_path, params: { profile_id: owner.id }
      assert_no_enqueued_jobs { get music_recommendations_path, headers: { "Accept-Language" => "es" } }
      assert_response :success
      assert_select "article.music-recommendation-card", 1 do
        assert_select "h2", "Candidate"
        assert_select "p", /favorito contenido de Seed Artist/
        assert_select "li", /ListenBrainz identifica/
        assert_select "a[href=?]", Contract.mb_url(ARTIST)
      end
      assert_equal [SEED], model.calls
      assert_equal 1, MediaItem.count
      get music_artist_path(nombre: "Seed Artist"), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select "section[aria-labelledby=artist-external-discoveries] .external-discovery-item" do
        assert_select "article .external-discovery-heading h3", text: "Candidate"
        assert_select ".external-discovery-reason", text: /ListenBrainz/
        assert_select ".external-discovery-sources a[href=?][rel='noopener noreferrer'][data-remote-focus]", Contract.mb_url(ARTIST), count: 1
        assert_select ".external-discovery-sources a[href=?][rel='noopener noreferrer'][data-remote-focus]", Contract.lb_url(SEED), count: 1
      end

      post sign_in_path, params: { profile_id: other.id }
      get music_recommendations_path
      assert_response :success
      assert_select "article.music-recommendation-card", count: 0
      refute_includes response.body, "Seed Artist"

      track(source, "Already in library", "Candidate", ARTIST).update!(available: false)
      post sign_in_path, params: { profile_id: owner.id }
      get music_recommendations_path
      assert_select "article.music-recommendation-card", count: 0
    end
  end

  test "external artist results exclude verified local relations without hiding a distinct homonym" do
    with_source do |source|
      owner=Profile.create!(name:"Owner")
      seed=track(source,"Seed song","Seed Artist",SEED)
      seed.record_catalog_metadata("embedded",{"genres"=>["Metal"]})
      owner.media_activities.create!(media_item:seed,favorite:true,played_at:Time.current)
      model=Model.new(publication,[],true)
      assert PublicWorkResearch.refresh(kind:"artist",seed_id:SEED,model:model)
      track(source,"Different artist song","Candidate",TRACK)
      post sign_in_path,params:{profile_id:owner.id}
      get music_recommendations_path
      assert_select "article.music-recommendation-card",count:1
      local=MediaCollection.create!(source_key:source.key,kind:"album",title:"Local album",artist:"Bandmates · Candidate alias",relative_path:"album",category:"Música",search_text:"local album",scan_token:"fixture")
      local.record_catalog_metadata("musicbrainz",{"credits"=>{"artist"=>[{"name"=>"Bandmates","musicbrainz_id"=>TRACK},{"name"=>"Candidate alias","musicbrainz_id"=>ARTIST}]},"genres"=>["Metal"]})
      input=LocalMusicRelationsInput.new(source:source,entry:seed.reload)
      ref=LocalMusicRelationsInput.reference(local)
      choice=input.candidates.find { |candidate| candidate["ref"]==ref }
      selection={"selections"=>[{"ref"=>ref,"evidence"=>[choice.fetch("facts").index { |fact| fact["type"]=="genre" }]}]}
      LocalMusicRelationPlan.create!(source_key:source.key,reference:LocalMusicRelationsInput.reference(seed),state:"completed",
        signature:input.signature,seed_signature:input.seed_signature,publication:input.publication(selection))
      assert_equal local,LocalMusicRelationPlan.cards_for(seed,source:source).sole.first
      assert_no_enqueued_jobs do
        get music_recommendations_path
        assert_select "article.music-recommendation-card",count:0
        get music_artist_path(nombre:"Seed Artist")
        assert_select "section[aria-labelledby=artist-external-discoveries]",count:0
        assert_select "section[aria-labelledby=artist-local-discoveries] .external-discovery-item",count:1
      end
      local.update!(available:false)
      get music_recommendations_path
      assert_select "article.music-recommendation-card",count:0
      assert_equal [SEED],model.calls
      assert_equal publication,PublicWorkResearch.sole.publication
    end
  end

  test "unverified artist credit never maps by name or triggers an external lookup" do
    with_source do |source|
      owner = Profile.create!(name: "Owner", avatar: "astronaut", accent_color: "#977bbf")
      local = track(source, "A seed track", "Seed Artist", SEED)
      local.record_catalog_metadata("musicbrainz", { "url" => "https://musicbrainz.org/recording/#{TRACK}",
        "credits" => { "artist" => [{ "name" => "Seed Artist" }] } })
      owner.media_activities.create!(media_item: local, favorite: true, played_at: Time.current)
      PublicWorkResearch.refresh(kind: "artist", seed_id: SEED, model: Model.new(publication, [], true))
      assert_empty MusicRecommendationSeeds.new(owner, source).seeds
      post sign_in_path, params: { profile_id: owner.id }
      assert_no_enqueued_jobs { get music_recommendations_path }
      assert_response :success
      assert_select "article.music-recommendation-card", count: 0
      assert_nil local.reload.imported_metadata.dig("musicbrainz", "credits", "artist", 0, "musicbrainz_id")
    end
  end

  test "failed refresh preserves last valid research and is not automatically retried" do
    model = Model.new(publication, [], true)
    now = Time.utc(2026, 12, 29)
    assert PublicWorkResearch.refresh(kind: "artist", seed_id: SEED, model: model, now: now)
    persisted = PublicWorkResearch.find_by!(seed_kind: "artist", seed_id: SEED)
    model.result = nil
    refute PublicWorkResearch.refresh(kind: "artist", seed_id: SEED, model: model, now: now + 1.day)
    assert_equal publication, persisted.reload.publication
    assert_equal "failed", persisted.state
    assert_nil PublicWorkResearch.refresh(kind: "artist", seed_id: SEED, model: model, now: now + 2.days)
    assert_equal [SEED, SEED], model.calls
  end

  private

  def with_source
    Dir.mktmpdir do |root|
      prior = ENV["MELOTRON_MEDIA_SOURCE"]
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      yield MediaSource.new
    ensure
      ENV["MELOTRON_MEDIA_SOURCE"] = prior
    end
  end

  def track(source, title, artist, mbid)
    item = MediaItem.create!(source_key: source.key, title: title, kind: "track", artist: artist,
      relative_path: "#{title}.flac", category: "Música", search_text: title, scan_token: "test", byte_size: 1,
      file_modified_at: Time.current)
    item.record_catalog_metadata("musicbrainz", { "credits" => { "artist" => [{ "name" => artist, "musicbrainz_id" => mbid }] } })
    item
  end

  def publication
    { "seed_name" => "Seed Artist", "recommendations" => [{ "artist_id" => ARTIST, "name" => "Candidate",
      "sources" => [Contract.mb_url(ARTIST), Contract.lb_url(SEED)], "evidence" => [{
        "relation" => "listenbrainz_similar_artist", "sources" => [Contract.lb_url(SEED)],
        "sample_recording_id" => TRACK, "sample_recording_listens" => 42
      }] }] }
  end
end
