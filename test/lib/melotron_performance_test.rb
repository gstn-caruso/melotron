require "test_helper"
require Rails.root.join("lib/melotron_performance/prometheus_text")

class MelotronPerformanceTest < ActiveSupport::TestCase
  test "rolling histogram expires old buckets but Prometheus lifetime stays monotonic" do
    time = 0.0
    registry = MelotronPerformance::Registry.new(clock: -> { time })
    registry.begin_request
    registry.finish_request(duration: 0.013, method: "GET", route: "/inicio", status: 200)
    registry.begin_request
    registry.finish_request(duration: 0.8, method: "GET", route: "/inicio", status: 503)
    registry.db_operation(duration: 0.003, cached: false)
    registry.db_operation(duration: 0.01, cached: true)
    registry.controller_action(db_seconds: 0.004, queries: 2)
    registry.cache_read(hit: true)
    registry.cache_read(hit: false)
    registry.job_duration(seconds: 0.2)
    report = registry.snapshot
    assert_equal 2, report[:histograms][:http][:count]
    assert_equal 0.025, report[:histograms][:http][:p50]
    assert_equal 1, report[:histograms][:http][:p95]
    assert_equal 1, report[:counters][:http_errors]
    assert_equal 1, report[:histograms][:db][:count]
    assert_equal 2, report[:histograms][:action_queries][:sum]
    assert_equal 1, report[:counters][:cache_hits]
    assert_equal 1, report[:counters][:cache_misses]
    assert_equal 0, report[:active]
    text = MelotronPerformance::PrometheusText.new(registry, process: { rss_bytes: 512, cpu_seconds: 1.5 }).render
    assert_includes text, "http_server_request_duration_seconds_count{http_request_method=\"GET\",http_route=\"/inicio\",http_response_status_code=\"200\"} 1"
    assert_includes text, 'db_client_operation_duration_seconds_count{db_system_name="sqlite"} 1'
    assert_includes text, "process_resident_memory_bytes 512"
    assert_includes text, "process_cpu_seconds_total 1.5"
    time = 3650
    assert_equal 0, registry.snapshot[:histograms][:http][:count]
    assert_equal 2, registry.exposition[:http].values.sum(&:count)
    assert_equal 1, registry.exposition[:counters][:cache_hits]
  end

  test "route cardinality and histogram buckets remain bounded under high traffic" do
    time = 0.0
    registry = MelotronPerformance::Registry.new(clock: -> { time })
    2000.times do |i|
      registry.begin_request
      registry.finish_request(duration: 0.01 + i.fdiv(1000), method: "GET", route: "/route#{i}", status: 200)
    end
    report = registry.snapshot
    assert_equal 2000, report[:histograms][:http][:count]
    assert_operator report[:routes].size, :<=, MelotronPerformance::Registry::MAX_ROUTE_ROWS
    assert_operator registry.exposition[:http].size, :<=, MelotronPerformance::Registry::MAX_HTTP_SERIES
    assert_equal 2000, registry.exposition[:http].values.sum(&:count)
    assert_equal 0, report[:active]
  end

  test "Rack body closure records real active lifecycle exactly once and only static route template" do
    old = ENV["MELOTRON_PERFORMANCE_ENABLED"]
    ENV["MELOTRON_PERFORMANCE_ENABLED"] = "1"
    time = 1.0
    registry = MelotronPerformance::Registry.new(clock: -> { time })
    router = Rails.application.routes.routes.find { |route| route.path.spec.to_s == "/titulo/:id(.:format)" }
    assert router
    app = ->(env) { env["action_dispatch.route"] = router; [200, { "content-type" => "text/plain" }, ["test"]] }
    middleware = MelotronPerformance::RequestMiddleware.new(app, registry: -> { registry }, clock: -> { time })
    env = { "REQUEST_METHOD" => "GET", "PATH_INFO" => "/titulo/PRIVATE-ID", "QUERY_STRING" => "secret=PRIVATE-PARAM", "HTTP_COOKIE" => "PRIVATE-COOKIE" }
    status, headers, body = middleware.call(env)
    assert_equal 200, status
    assert_equal "text/plain", headers["content-type"]
    assert_equal 1, registry.snapshot[:active]
    time = 2.2
    rendered = +""
    body.each { |chunk| rendered << chunk }
    assert_equal "test", rendered
    body.close
    body.close
    assert_equal 0, registry.snapshot[:active]
    assert_equal 1, registry.snapshot[:histograms][:http][:count]
    assert_equal "/titulo/:id", registry.snapshot[:routes].first.first
    export = MelotronPerformance::PrometheusText.new(registry, process: {}).render
    assert_includes export, 'http_route="/titulo/:id"'
    refute_includes export, "PRIVATE-"
  ensure
    ENV["MELOTRON_PERFORMANCE_ENABLED"] = old
  end

  test "unmatched requests do not use an arbitrary URL as metric label" do
    old = ENV["MELOTRON_PERFORMANCE_ENABLED"]
    ENV["MELOTRON_PERFORMANCE_ENABLED"] = "1"
    registry = MelotronPerformance::Registry.new
    app = ->(_) { [404, {}, []] }
    _, _, body = MelotronPerformance::RequestMiddleware.new(app, registry: -> { registry }).call({ "REQUEST_METHOD" => "GET", "PATH_INFO" => "/private-user-id" })
    body.close
    text = MelotronPerformance::PrometheusText.new(registry, process: {}).render
    assert_includes text, 'http_response_status_code="404"'
    refute_includes text, "private-user-id"
    refute_includes text, "http_route="
  ensure
    ENV["MELOTRON_PERFORMANCE_ENABLED"] = old
  end
end
