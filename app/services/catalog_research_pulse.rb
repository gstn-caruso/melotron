# One heartbeat job, not one job per poll. Stay within a short idle-loop
# window and never interrupt an already admitted research turn.
class CatalogResearchPulse
  POLL_INTERVAL = 1.0
  WINDOW = 55.0
  CONTINUE = %i[busy published].freeze

  def initialize(schedule:, monotonic: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) },
    sleeper: ->(seconds) { sleep(seconds) })
    @schedule, @monotonic, @sleeper = schedule, monotonic, sleeper
  end

  def call
    deadline = @monotonic.call + WINDOW
    while @monotonic.call < deadline
      started = @monotonic.call
      @schedule.tick
      break unless CONTINUE.include?(@schedule.last_outcome)
      # A turn takes its own time; no concurrent queueing while it runs.
      delay = [started + POLL_INTERVAL, deadline].min - @monotonic.call
      @sleeper.call(delay) if delay.positive?
    end
  end
end
