require "test_helper"
require Rails.root.join("lib/melotron_codex_saga/bridge_server")

class AdministrationTelevisionResearchTest < ActionDispatch::IntegrationTest
  setup do
    @keys = %w[MELOTRON_ADMIN_PROFILE_IDS MELOTRON_TV_RESEARCH_ENABLED MELOTRON_TV_RESEARCH_SOCKET MELOTRON_TV_RESEARCH_COUNTRIES]
    @previous = ENV.to_h.slice(*@keys)
    @admin = Profile.create!(name:"Research admin fixture",password:"synthetic-pass")
    @viewer = Profile.create!(name:"Research viewer fixture")
    ENV.update("MELOTRON_ADMIN_PROFILE_IDS"=>@admin.id.to_s,"MELOTRON_TV_RESEARCH_ENABLED"=>"1","MELOTRON_TV_RESEARCH_SOCKET"=>"/fake/socket","MELOTRON_TV_RESEARCH_COUNTRIES"=>"AR,VE")
    @bridge_dir = Dir.mktmpdir("tv-research-status")
    path = File.join(@bridge_dir,"status.sock")
    ENV["MELOTRON_TV_RESEARCH_SOCKET"]=path
    @bridge_provider = Object.new
    @bridge_provider.define_singleton_method(:television_research_ready_countries) { |data| data["countries"] & %w[AR VE] }
    @bridge = Thread.new { MelotronCodexSaga::BridgeServer.new(path:path,provider:@bridge_provider).run }
    Timeout.timeout(2) { sleep 0.01 until File.socket?(path) && (File.stat(path).mode & 0o777) == 0o600 }
    @candidate = TelevisionChannelCandidate.create!(country:"AR",qid:"Q123",name:"Candidate",official_url:"https://fixture.example/live",
      provider:"youtube_video",provider_id:"abcdefghijk",source_url:"https://www.wikidata.org/wiki/Q123")
    @lead = TelevisionChannelCandidate.create!(country:"VE",qid:"Q456",name:"Lead",official_url:"https://other.example",
      provider:"youtube_channel",provider_id:"UCabcdefghijklmnopqrstuv",source_url:"https://www.wikidata.org/wiki/Q456")
  end

  teardown do
    @bridge&.kill
    @bridge&.join
    FileUtils.remove_entry(@bridge_dir) if @bridge_dir && File.directory?(@bridge_dir)
    @keys.each { |key| ENV[key] = @previous[key] }
  end

  test "administrator sees leads separately and schedules only a configured country" do
    post sign_in_path, params:{profile_id:@viewer.id}
    assert_no_enqueued_jobs only: ResearchTelevisionChannelsJob do
      post administration_tv_research_path, params:{country:"AR"}
      assert_response :forbidden
    end
    post sign_in_path, params:{profile_id:@admin.id,password:"synthetic-pass"}
    get administration_tv_path
    assert_response :success
    assert_select '.tv-research-candidate[data-provider=youtube_video]', count:1
    assert_select '.tv-research-candidate[data-provider=youtube_channel]', count:1
    assert_select 'iframe, video', count:0
    assert_enqueued_with(job:ResearchTelevisionChannelsJob,args:[{country:"AR"}]) do
      post administration_tv_research_path,params:{country:"AR"}
      assert_redirected_to administration_tv_path
    end
    assert_no_enqueued_jobs only: ResearchTelevisionChannelsJob do
      post administration_tv_research_path,params:{country:"US"}
      assert_response :unprocessable_entity
      ENV["MELOTRON_TV_RESEARCH_ENABLED"]="0"
      post administration_tv_research_path,params:{country:"AR"}
      assert_response :unprocessable_entity
    end
  end

  test "absent, unknown or denied host readiness never enqueues a request" do
    post sign_in_path,params:{profile_id:@admin.id,password:"synthetic-pass"}
    @bridge_provider.define_singleton_method(:television_research_ready_countries) { |_| [] }
    assert_no_enqueued_jobs only:ResearchTelevisionChannelsJob do
      post administration_tv_research_path,params:{country:"AR"}
      assert_response :unprocessable_entity
    end
    get administration_tv_path
    assert_select "form[action=?]",administration_tv_research_path,count:0
    ENV["MELOTRON_TV_RESEARCH_SOCKET"]=File.join(@bridge_dir,"absent.sock")
    assert_no_enqueued_jobs only:ResearchTelevisionChannelsJob do
      post administration_tv_research_path,params:{country:"AR"}
      assert_response :unprocessable_entity
    end
    assert_empty TelevisionResearchAttempt.all
  end

  test "a spent daily TV opportunity does not enqueue another job" do
    post sign_in_path,params:{profile_id:@admin.id,password:"synthetic-pass"}
    TelevisionResearchAttempt.create!(country:"VE",state:"completed",started_at:Time.current,finished_at:Time.current)
    assert_no_enqueued_jobs only: ResearchTelevisionChannelsJob do
      post administration_tv_research_path,params:{country:"AR"}
      assert_response :unprocessable_entity
    end
    get administration_tv_path
    assert_select "form[action=?]",administration_tv_research_path,count:0
  end

  test "global uncertain research blocks manual launch and existing channel review does not change configuration" do
    post sign_in_path, params:{profile_id:@admin.id,password:"synthetic-pass"}
    channel = TelevisionChannel.create!(country:"AR",name:"Existing official",official_url:@candidate.official_url,enabled:false)
    original = channel.attributes
    get administration_tv_path(candidate_id:@candidate.id)
    assert_response :success
    assert_select "details[open] input[name='television_channel[name]'][value='Existing official']"
    assert_select "details[open] input[name='television_channel[youtube_id]'][value=abcdefghijk]", count:0
    assert_equal original, channel.reload.attributes
    TelevisionResearchAttempt.create!(country:"AR",state:"failed",started_at:Time.current,blocking_failure:true)
    assert_no_enqueued_jobs only: ResearchTelevisionChannelsJob do
      post administration_tv_research_path, params:{country:"AR"}
      assert_response :unprocessable_entity
    end
    get administration_tv_path
    assert_select "form[action=?]", administration_tv_research_path, count:0
  end

  test "corrected playback can be explicitly reviewed without falsely associating the candidate" do
    post sign_in_path,params:{profile_id:@admin.id,password:"synthetic-pass"}
    post administration_tv_path,params:{candidate_id:@candidate.id,television_channel:@candidate.review_attributes.merge("youtube_id"=>"zyxwvutsrqp","authorized"=>true)}
    assert_redirected_to administration_tv_path
    assert_equal "pending", @candidate.reload.state
    patch review_administration_tv_candidate_path(@candidate)
    assert_redirected_to administration_tv_path
    assert_equal "reviewed", @candidate.reload.state
    patch dismiss_administration_tv_candidate_path(@candidate)
    assert_equal "reviewed", @candidate.reload.state
    refute @candidate.register_if_matches!(TelevisionChannel.find_by!(official_url:@candidate.official_url))
    refute @candidate.dismiss!
  end

  test "video review prepopulates but requires explicit authorization, never activates by itself" do
    post sign_in_path, params:{profile_id:@admin.id,password:"synthetic-pass"}
    get administration_tv_path(candidate_id:@candidate.id)
    assert_response :success
    assert_select "form[action=?]", administration_tv_path, count:1 do
      assert_select 'input[name="television_channel[youtube_id]"][value=abcdefghijk]'
      assert_select 'input[type=checkbox][name="television_channel[authorized]"][checked]', count:0
      assert_select 'input[type=checkbox][name="television_channel[enabled]"][checked]', count:0
    end
    assert_no_difference "TelevisionChannel.count" do
      post administration_tv_path, params:{candidate_id:@candidate.id,television_channel:@candidate.review_attributes}
      assert_response :unprocessable_entity
    end
    assert_equal "pending", @candidate.reload.state
    assert_difference "TelevisionChannel.count", 1 do
      post administration_tv_path, params:{candidate_id:@candidate.id,television_channel:@candidate.review_attributes.merge("authorized"=>true)}
      assert_redirected_to administration_tv_path
    end
    assert_equal "registered", @candidate.reload.state
    refute TelevisionChannel.find_by!(official_url:@candidate.official_url).enabled?
    get administration_tv_path(candidate_id:@lead.id)
    assert_select 'input[name="television_channel[youtube_id]"][value=UCabcdefghijklmnopqrstuv]', count:0
    patch dismiss_administration_tv_candidate_path(@lead)
    assert_redirected_to administration_tv_path
    assert_equal "dismissed", @lead.reload.state
  end
end
