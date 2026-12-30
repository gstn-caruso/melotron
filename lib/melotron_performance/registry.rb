require "thread"
require_relative "histogram"

module MelotronPerformance
  class Registry
    MINUTES = 60
    MAX_HTTP_SERIES = 256
    MAX_ROUTE_ROWS = 64
    METHODS = %w[GET HEAD POST PATCH PUT DELETE OPTIONS TRACE CONNECT].freeze
    HISTOGRAMS = { http: Histogram::SECONDS, db: Histogram::SECONDS, action_db: Histogram::SECONDS,
      action_queries: Histogram::COUNTS, job: Histogram::SECONDS }.freeze
    COUNTERS = %i[http_errors cache_hits cache_misses].freeze

    class Minute
      attr_reader :histograms, :counters, :routes
      def initialize
        @histograms = HISTOGRAMS.transform_values { |bounds| Histogram.new(bounds) }
        @counters = Hash.new(0)
        @routes = {}
      end
    end

    def initialize(clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, wall: -> { Time.now.utc })
      @clock, @wall = clock, wall
      @started = @clock.call
      @started_at = @wall.call
      @mutex = Mutex.new
      @minutes = {}
      @lifetime = Minute.new
      @http_series = {}
      @active = 0
    end

    def begin_request
      @mutex.synchronize { @active += 1 }
    end

    def finish_request(duration:, method:, route:, status:)
      method = METHODS.include?(method.to_s) ? method.to_s : "_OTHER"
      code = Integer(status, exception: false)
      code = nil unless code&.between?(100, 599)
      @mutex.synchronize do
        @active -= 1 if @active.positive?
        return unless valid_duration?(duration)

        minute = current_minute
        observe(:http, duration, minute)
        increment(:http_errors, minute) if code && code >= 500
        route = route.to_s.freeze if route.present?
        add_route(minute, route, duration)
        labels = [route, method, code]
        labels = [nil, "_OTHER", nil] if !@http_series.key?(labels) && @http_series.size >= MAX_HTTP_SERIES - 1
        (@http_series[labels] ||= Histogram.new).observe(duration)
      end
    end

    def db_operation(duration:, cached:)
      return if cached || !valid_duration?(duration)
      @mutex.synchronize { observe(:db, duration, current_minute) }
    end

    def controller_action(db_seconds:, queries:)
      @mutex.synchronize do
        minute = current_minute
        observe(:action_db, db_seconds, minute) if valid_duration?(db_seconds)
        observe(:action_queries, queries, minute) if queries.is_a?(Integer) && queries >= 0
      end
    end

    def cache_read(hit:)
      return unless hit == true || hit == false
      @mutex.synchronize { increment(hit ? :cache_hits : :cache_misses, current_minute) }
    end

    def job_duration(seconds:)
      return unless valid_duration?(seconds)
      @mutex.synchronize { observe(:job, seconds, current_minute) }
    end

    def snapshot
      @mutex.synchronize do
        prune
        totals = Minute.new
        @minutes.each_value do |minute|
          minute.histograms.each { |key, value| totals.histograms.fetch(key).merge!(value) }
          minute.counters.each { |key, value| totals.counters[key] += value }
          minute.routes.each { |key, value| (totals.routes[key] ||= Histogram.new).merge!(value) }
        end
        { started_at: @started_at, observed_seconds: [@clock.call - @started, MINUTES * 60].min.to_i,
          active: @active, histograms: totals.histograms.transform_values(&:summary), counters: totals.counters.dup,
          routes: totals.routes.map { |key, histogram| [key, histogram.summary] }.sort_by { |key, summary| [-summary.fetch(:count), key] } }
      end
    end

    # Lifetime counters/histograms are monotonic until this process restarts;
    # never export the rotating dashboard window as a Prometheus counter.
    def exposition
      @mutex.synchronize do
        { active: @active, started_at: @started_at, lifetime: @lifetime.histograms.transform_values(&:copy),
          counters: @lifetime.counters.dup, http: @http_series.transform_values(&:copy) }
      end
    end

    private

    def valid_duration?(duration) = duration.is_a?(Numeric) && duration.finite? && duration >= 0

    def minute_number = (@clock.call / 60).floor

    def current_minute
      number = minute_number
      unless @minutes.key?(number)
        prune(number)
        @minutes[number] = Minute.new
      end
      @minutes.fetch(number)
    end

    def prune(number = minute_number)
      @minutes.delete_if { |key, _| key <= number - MINUTES }
    end

    def observe(key, value, minute)
      minute.histograms.fetch(key).observe(value)
      @lifetime.histograms.fetch(key).observe(value)
    end

    def increment(key, minute)
      minute.counters[key] += 1
      @lifetime.counters[key] += 1
    end

    def add_route(minute, route, duration)
      return unless route
      return if !minute.routes.key?(route) && minute.routes.size >= MAX_ROUTE_ROWS
      (minute.routes[route] ||= Histogram.new).observe(duration)
    end
  end
end
