require "test_helper"

class CatalogResearchPulseTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  Schedule = Struct.new(:outcomes, :ticks, :last_outcome) do
    def tick
      ticks << :tick
      self.last_outcome = outcomes.shift || :busy
    end
  end

  test "busy lock polls once per second inside one finite heartbeat without enqueueing jobs" do
    schedule = Schedule.new([], [], nil)
    clock = 0.0
    sleeps = []
    pulse = CatalogResearchPulse.new(schedule: schedule, monotonic: -> { clock },
      sleeper: ->(seconds) { sleeps << seconds; clock += seconds })
    assert_no_enqueued_jobs { pulse.call }
    assert_equal 55, schedule.ticks.size
    assert_equal [1.0], sleeps.uniq
    assert_equal 55.0, clock
  end

  test "empty budget disabled or failed attempt stops early without another call" do
    %i[idle budget blocked disabled failed].each do |outcome|
      schedule = Schedule.new([outcome], [], nil)
      CatalogResearchPulse.new(schedule: schedule, monotonic: -> { 0 }, sleeper: ->(_) { flunk "must not wait" }).call
      assert_equal 1, schedule.ticks.size
    end
  end

  test "a long admitted turn completes without interruption or another concurrent tick" do
    clock = 0
    schedule = Schedule.new([:published], [], nil)
    schedule.define_singleton_method(:tick) do
      ticks << :tick
      clock += 80
      self.last_outcome = :published
    end
    CatalogResearchPulse.new(schedule:schedule, monotonic: -> { clock }, sleeper: ->(_) { flunk "past deadline" }).call
    assert_equal 1, schedule.ticks.size
    assert_equal 80, clock
  end

  test "completed short turns may select a next due seed at one-second interval, not parallel" do
    clock = 0.0
    schedule = Schedule.new([:published, :published, :idle], [], nil)
    CatalogResearchPulse.new(schedule:schedule, monotonic: -> { clock }, sleeper: ->(seconds) { clock += seconds }).call
    assert_equal 3, schedule.ticks.size
    assert_equal 2.0, clock
  end
end
