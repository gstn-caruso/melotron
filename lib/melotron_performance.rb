require_relative "melotron_performance/registry"
require_relative "melotron_performance/request_middleware"

module MelotronPerformance
  class << self
    def enabled? = ENV["MELOTRON_PERFORMANCE_ENABLED"] == "1"

    def registry
      return @registry if @pid == Process.pid && @registry

      # Puma/Solid Queue fork separate processes: never present parent process
      # inherited observations as this worker's metrics.
      @registry_mutex ||= Mutex.new
      @registry_mutex.synchronize do
        if @pid != Process.pid
          @pid = Process.pid
          @registry = Registry.new
        end
        @registry
      end
    end

    def route_template(env)
      route = env["action_dispatch.route"]
      return unless route.respond_to?(:path)

      # Only router-owned static patterns from this Rails route set, never
      # PATH_INFO, request parameters, headers or query string.
      pattern = route.path.spec.to_s
      allowed = Rails.application.routes.routes.map { |r| r.path.spec.to_s }.to_set unless @route_patterns
      @route_patterns ||= allowed.freeze
      pattern.delete_suffix("(.:format)").freeze if @route_patterns.include?(pattern) && pattern.bytesize <= 160
    rescue StandardError
      nil
    end

    def subscribe!
      return if @subscribed
      @subscribed = true
      ActiveSupport::Notifications.monotonic_subscribe("sql.active_record") do |_name, start, finish, _id, payload|
        observe { registry.db_operation(duration: finish - start, cached: payload[:cached]) }
      end
      ActiveSupport::Notifications.monotonic_subscribe("process_action.action_controller") do |_name, _start, _finish, _id, payload|
        next unless enabled?
        seconds = payload[:db_runtime] / 1000.0 if payload[:db_runtime].is_a?(Numeric)
        observe { registry.controller_action(db_seconds: seconds, queries: payload[:queries_count]) }
      end
      ActiveSupport::Notifications.monotonic_subscribe("cache_read.active_support") do |_name, _start, _finish, _id, payload|
        observe { registry.cache_read(hit: payload[:hit]) }
      end
      ActiveSupport::Notifications.monotonic_subscribe("perform.active_job") do |_name, start, finish, _id, _payload|
        observe { registry.job_duration(seconds: finish - start) }
      end
    end

    private

    def observe
      yield if enabled?
    rescue StandardError
      # A local diagnostic must never change the request or job outcome.
      nil
    end
  end
end
