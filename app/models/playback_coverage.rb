# Covered media time, not the current seek position or wall-clock consumption.
# The bounded union avoids counting loops or repeated overlapping intervals twice.
class PlaybackCoverage
  MAX_RANGES = 128
  MAX_MS = 30.days.to_i * 1000

  attr_reader :id, :ranges

  def self.parse(input)
    return unless input.is_a?(Hash) || input.is_a?(ActionController::Parameters)

    id, ranges = input.values_at(:id, :ranges)
    return unless id.is_a?(String) && id.match?(/\A[0-9a-f]{32}\z/) && ranges.is_a?(Array) &&
      ranges.size <= MAX_RANGES && ranges.all? { |range| valid_range?(range) }

    new(id, merge(ranges))
  end

  def self.valid_range?(range)
    range.is_a?(Array) && range.size == 2 && range.all? { |point| point.is_a?(Integer) && point.between?(0, MAX_MS) } &&
      range[0] < range[1]
  end

  def self.merge(ranges)
    ranges.sort.each_with_object([]) do |(start, finish), result|
      if result.last && start <= result.last[1]
        result.last[1] = [result.last[1], finish].max
      else
        result << [start, finish]
      end
    end.sort_by { |start, finish| [start - finish, start] }.first(MAX_RANGES).sort
  end

  def initialize(id, ranges)
    @id, @ranges = id, ranges
  end

  def consistent_with?(consumption)
    return false unless consumption && consumption.id == id

    # Video controls allow at most 2x playback. The browser's measured
    # wall clock floors each sample and tolerates small scheduling jitter,
    # so cumulative coverage needs a modest allowance at that boundary.
    # An empty observation still cannot claim coverage.
    milliseconds = consumption.months.values.sum
    covered = ranges.sum { |start, finish| finish - start }
    tolerance = [milliseconds / 20, [500, milliseconds / 2].min].max
    covered.zero? || (milliseconds.positive? && covered <= milliseconds * 2 + tolerance)
  end

  def verified_for(item, reported_duration)
    metadata = item.file_metadata
    return unless metadata&.current_for?(item) && metadata.data.is_a?(Hash)

    duration = if item.audio?
      MediaProbe.audio_duration(metadata.data)
    else
      Float(metadata.data.dig("format", "duration"), exception: false)
    end
    return unless duration&.finite? && duration.positive? && duration <= 30.days.to_i &&
      reported_duration.positive? && (duration - reported_duration).abs <= [2.0, [duration * 0.01, 0.1].max].min

    milliseconds = (duration * 1000).round
    return unless milliseconds.positive? && ranges.all? { |_, finish| finish <= milliseconds + 1000 }

    Verified.new(id, ranges.filter_map { |start, finish| [start, [finish, milliseconds].min] if start < milliseconds },
      milliseconds, MediaFileRevision.of(item).artifact_key)
  end

  Verified = Data.define(:id, :ranges, :duration_ms, :revision) do
    def complete?(intervals = ranges)
      intervals.sum { |start, finish| finish - start } * 4 >= duration_ms * 3
    end

    def record(activity, position:)
      previous = activity.playback_coverage
      same_revision = previous["revision"] == revision
      same_playback = same_revision && previous["session"] == id
      first_position = ranges.first&.first || (position * 1000)
      resumed = same_revision && !activity.completed? && !complete?(previous.fetch("ranges", [])) &&
        (first_position - activity.position * 1000).abs <= 2000
      combined = PlaybackCoverage.merge((same_playback || resumed ? previous.fetch("ranges", []) : []) + ranges)
      activity.playback_coverage = { "session" => id, "revision" => revision, "ranges" => combined }
      complete?(combined)
    end
  end
end
