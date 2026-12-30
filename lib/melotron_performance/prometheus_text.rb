module MelotronPerformance
  # Prometheus text exposition (0.0.4), with OpenTelemetry HTTP/DB semantic
  # metric names translated to Prometheus's seconds suffix/underscore style.
  class PrometheusText
    def initialize(registry, process:, queue: nil, research: nil, research_usage: nil)
      @snapshot = registry.exposition
      @process = process
      @queue = queue
      @research = research
      @research_usage = research_usage
    end

    def render
      lines = []
      metric(lines, "http_server_request_duration_seconds", "histogram", "HTTP server request duration until Rack response body closes, in seconds.")
      @snapshot.fetch(:http).each do |(route, method, status), histogram|
        labels = { http_request_method: method, http_route: route, http_response_status_code: status }.compact
        histogram_lines(lines, "http_server_request_duration_seconds", histogram, labels)
      end
      metric(lines, "http_server_active_requests", "gauge", "Requests currently in the measured Rack application in this process.")
      sample(lines, "http_server_active_requests", @snapshot.fetch(:active))
      histograms = @snapshot.fetch(:lifetime)
      metric(lines, "db_client_operation_duration_seconds", "histogram", "Duration of non-cached Active Record SQL events in this process, in seconds.")
      histogram_lines(lines, "db_client_operation_duration_seconds", histograms.fetch(:db), { db_system_name: "sqlite" })
      {
        "melotron_controller_db_duration_seconds" => [:action_db, "Rails-reported database time per controller action, in seconds."],
        "melotron_controller_queries" => [:action_queries, "Number of SQL queries reported by Rails for each controller action."],
        "melotron_job_duration_seconds" => [:job, "Active Job execution duration observed in this process, in seconds."]
      }.each do |name, (key, help)|
        metric(lines, name, "histogram", help)
        histogram_lines(lines, name, histograms.fetch(key), {})
      end
      counters = @snapshot.fetch(:counters)
      metric(lines, "melotron_cache_reads_total", "counter", "Rails cache read outcomes in this process.")
      sample(lines, "melotron_cache_reads_total", counters.fetch(:cache_hits, 0), { result: "hit" })
      sample(lines, "melotron_cache_reads_total", counters.fetch(:cache_misses, 0), { result: "miss" })
      metric(lines, "melotron_http_server_errors_total", "counter", "Completed measured HTTP responses with status 5xx in this process.")
      sample(lines, "melotron_http_server_errors_total", counters.fetch(:http_errors, 0))
      metric(lines, "process_cpu_seconds_total", "counter", "Total user and system CPU time of this process in seconds.")
      sample(lines, "process_cpu_seconds_total", @process[:cpu_seconds]) if @process[:cpu_seconds]
      metric(lines, "process_resident_memory_bytes", "gauge", "Resident memory of this process in bytes, from procfs.")
      sample(lines, "process_resident_memory_bytes", @process[:rss_bytes]) if @process[:rss_bytes]
      queue_metrics(lines) if @queue
      research_metrics(lines) if @research
      research_usage_metrics(lines) if @research_usage
      lines.join("\n") + "\n"
    end

    private

    def queue_metrics(lines)
      metric(lines, "melotron_queue_jobs", "gauge", "Persisted Solid Queue execution counts by state.")
      @queue.fetch(:states).each { |state, count| sample(lines, "melotron_queue_jobs", count, { state: state }) }
      { oldest_ready_seconds: "Oldest ready execution age", oldest_claimed_seconds: "Oldest claimed execution age" }.each do |key, help|
        next unless @queue[key]
        name = "melotron_queue_#{key}"
        metric(lines, name, "gauge", "#{help} in seconds.")
        sample(lines, name, @queue[key])
      end
      metric(lines, "melotron_queue_finished_jobs_last_hour", "gauge", "Jobs finished in the last hour as retained by Solid Queue.")
      sample(lines, "melotron_queue_finished_jobs_last_hour", @queue.fetch(:finished_count))
    end

    def research_metrics(lines)
      metric(lines, "melotron_public_research_dossiers", "gauge", "Persisted public research dossiers by publication state, not model usage.")
      %w[idle running completed failed].each { |state| sample(lines, "melotron_public_research_dossiers", @research.fetch(state, 0), { state: state }) }
    end

    def research_usage_metrics(lines)
      name = "melotron_public_research_attempts_last_24h"
      metric(lines, name, "gauge", "General research attempts started in the last 24 hours, by measured usage availability.")
      %i[known unknown no_turn].each { |state| sample(lines, name, @research_usage.fetch(state), { usage: state }) }
      return if @research_usage.fetch(:tokens).nil?
      name = "melotron_public_research_official_tokens_last_24h"
      metric(lines, name, "gauge", "Sum of official reported totalTokens for known general research attempts started in the last 24 hours; excludes unknown usage.")
      sample(lines, name, @research_usage.fetch(:tokens))
    end

    def metric(lines, name, type, help)
      lines << "# HELP #{name} #{help}" << "# TYPE #{name} #{type}"
    end

    def histogram_lines(lines, name, histogram, labels)
      cumulative = 0
      histogram.buckets.each_with_index do |count, index|
        cumulative += count
        boundary = histogram.bounds[index] || "+Inf"
        sample(lines, "#{name}_bucket", cumulative, labels.merge(le: boundary))
      end
      sample(lines, "#{name}_sum", histogram.sum, labels)
      sample(lines, "#{name}_count", histogram.count, labels)
    end

    def sample(lines, name, value, labels = {})
      text = labels.map { |key, label| "#{key}=\"#{escape(label)}\"" }.join(",")
      lines << "#{name}#{"{#{text}}" if text.present?} #{value}"
    end

    def escape(value)
      value.to_s.gsub(/[\\"\n]/) { |character| { "\\" => "\\\\", "\"" => "\\\"", "\n" => "\\n" }.fetch(character) }
    end
  end
end
