require "test_helper"

class AdministrationPerformanceTest < ActionDispatch::IntegrationTest
  setup do
    @old_flag = ENV["MELOTRON_PERFORMANCE_ENABLED"]
    @old_admins = ENV["MELOTRON_ADMIN_PROFILE_IDS"]
    @admin = Profile.create!(name: "Synthetic admin", password: "synthetic-pass")
    @viewer = Profile.create!(name: "Private viewer profile", password: "synthetic-pass")
    ENV["MELOTRON_ADMIN_PROFILE_IDS"] = @admin.id.to_s
    ENV["MELOTRON_PERFORMANCE_ENABLED"] = "1"
  end

  teardown do
    ENV["MELOTRON_PERFORMANCE_ENABLED"] = @old_flag
    ENV["MELOTRON_ADMIN_PROFILE_IDS"] = @old_admins
  end

  test "feature disabled and ordinary profiles cannot access dashboard or metrics export" do
    sign_in(@viewer)
    get administration_performance_path
    assert_response :forbidden
    get administration_metrics_path
    assert_response :forbidden
    sign_in(@admin)
    ENV["MELOTRON_PERFORMANCE_ENABLED"] = "0"
    get administration_performance_path
    assert_response :not_found
    get administration_metrics_path
    assert_response :not_found
  end

  test "authorized dashboard and export contain aggregate data and no sensitive input" do
    sign_in(@admin)
    # Synthetic samples also exercise the UI when test boot has collection off.
    registry = MelotronPerformance.registry
    registry.begin_request
    registry.finish_request(duration: 0.08, method: "GET", route: "/inicio", status: 200)
    registry.db_operation(duration: 0.01, cached: false)
    registry.controller_action(db_seconds: 0.015, queries: 3)
    registry.cache_read(hit: true)
    get administration_performance_path, params: { private_token: "PRIVATE-SENSITIVE-VALUE" }, headers: { "Accept-Language" => "es" }
    assert_response :success
    assert_select "h1", text: "Rendimiento"
    assert_select "h2", text: "Base de datos"
    assert_select "h2", text: "Investigación y uso del modelo"
    assert_includes response.body, "No verificado"
    assert_includes response.body, "/inicio"
    assert_not_includes response.body, "PRIVATE-SENSITIVE-VALUE"
    assert_not_includes response.body, @viewer.name
    get administration_metrics_path, params: { private_token: "PRIVATE-SENSITIVE-VALUE" }
    assert_response :success
    assert_includes response.headers["Content-Type"], "text/plain"
    assert_includes response.headers["Cache-Control"], "no-store"
    assert_includes response.body, "# TYPE http_server_request_duration_seconds histogram"
    assert_includes response.body, "# TYPE db_client_operation_duration_seconds histogram"
    assert_not_includes response.body, "PRIVATE-SENSITIVE-VALUE"
    assert_not_includes response.body, @viewer.name
    assert_not_includes response.body, "synthetic-pass"
    assert_not_includes response.body, "account_id"
    assert_not_includes response.body, "melotron_public_research_official_tokens_last_24h "
  end

  test "official tokens count measured attempts only and distinguish uncertain or unstarted requests" do
    dossier = PublicWorkResearch.create!(seed_kind: "movie", seed_id: "tt1234567")
    now = Time.current
    tokens = { "inputTokens" => 100, "cachedInputTokens" => 10, "outputTokens" => 50, "reasoningOutputTokens" => 5, "totalTokens" => 150 }
    attempts = [
      { state: "completed", turn_started: true, tokens: tokens },
      { state: "failed", turn_started: true, tokens: nil },
      { state: "failed", turn_started: false, tokens: nil },
      { state: "running", turn_started: nil, tokens: nil },
      { state: "completed", turn_started: true, tokens: tokens, started_at: now - 2.days }
    ]
    attempts.each_with_index do |attributes, index|
      PublicWorkResearchAttempt.create!({ public_work_research: dossier, request_token: "PRIVATE-REQUEST-#{index}", started_at: now - 1.minute }.merge(attributes))
    end
    sign_in(@admin)
    get administration_performance_path, headers: { "Accept-Language" => "es" }
    assert_response :success
    assert_select "section[aria-labelledby=performance-research]" do
      assert_select "dd", text: "150"
      assert_select "dd", text: "2"
    end
    get administration_metrics_path
    assert_response :success
    assert_includes response.body, "melotron_public_research_official_tokens_last_24h 150"
    assert_includes response.body, 'melotron_public_research_attempts_last_24h{usage="known"} 1'
    assert_includes response.body, 'melotron_public_research_attempts_last_24h{usage="unknown"} 2'
    assert_includes response.body, 'melotron_public_research_attempts_last_24h{usage="no_turn"} 1'
    assert_not_includes response.body, "tt1234567"
    assert_not_includes response.body, "PRIVATE-REQUEST"
  end

  test "instrumentation preserves partial file delivery without buffering or returning private path in metrics" do
    previous = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir do |directory|
      ENV["MELOTRON_MEDIA_SOURCE"] = directory
      File.binwrite(File.join(directory, "Synthetic.mp4"), "0123456789")
      LibraryScan.new(MediaSource.new).call
      item = MediaItem.in_source(MediaSource.new).sole
      sign_in(@admin)
      get media_stream_path(item), headers: { "Range" => "bytes=2-5" }
      assert_response :partial_content
      assert_equal "2345", response.body
      assert_equal "bytes 2-5/10", response.headers["Content-Range"]
      get administration_metrics_path
      assert_response :success
      assert_not_includes response.body, directory
      assert_not_includes response.body, "Synthetic.mp4"
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = previous
  end

  private

  def sign_in(profile)
    post sign_in_path, params: { profile_id: profile.id, password: "synthetic-pass" }
  end
end
