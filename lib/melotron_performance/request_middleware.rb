require "rack/body_proxy"

module MelotronPerformance
  class RequestMiddleware
    def initialize(app, registry: -> { MelotronPerformance.registry }, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) })
      @app, @registry, @clock = app, registry, clock
    end

    def call(env)
      return @app.call(env) unless MelotronPerformance.enabled?
      registry = safe_registry
      return @app.call(env) unless registry
      started = @clock.call
      method = env["REQUEST_METHOD"]
      measuring = begin_request(registry)
      return @app.call(env) unless measuring
      status, headers, body = @app.call(env)
      route = MelotronPerformance.route_template(env)
      # Rack closes the body after delivery; the proxy delegates every other
      # operation, including file/stream bodies. Never read or buffer it here.
      proxy = Rack::BodyProxy.new(body) do
        finish_request(registry, started, method, route, status)
      end
      [status, headers, proxy]
    rescue Exception # maintain the original Rack error and close bookkeeping
      finish_request(registry, started, method, nil, nil) if measuring && registry && started
      raise
    end

    private

    def safe_registry
      @registry.call
    rescue StandardError
      nil
    end

    def begin_request(registry)
      registry.begin_request
      true
    rescue StandardError
      false
    end

    def finish_request(registry, started, method, route, status)
      registry.finish_request(duration: @clock.call - started, method: method, route: route, status: status)
    rescue StandardError
      nil
    end
  end
end
