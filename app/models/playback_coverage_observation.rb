# Untrusted browser observation. Validate both the matching measurement and the
# current indexed duration before constructing a domain PlaybackCoverage.
class PlaybackCoverageObservation
  MAX_MS = 30.days.to_i * 1000

  attr_reader :id, :ranges

  def self.parse(input)
    return unless input.is_a?(Hash) || input.is_a?(ActionController::Parameters)

    id, ranges = input.values_at(:id, :ranges)
    return unless id.is_a?(String) && id.match?(/\A[0-9a-f]{32}\z/) && ranges.is_a?(Array) &&
      ranges.size <= PlaybackCoverage::MAX_RANGES && ranges.all? { |range| valid_range?(range) }

    new(id, ranges)
  end

  def self.valid_range?(range)
    range.is_a?(Array) && range.size == 2 && range.all? { |point| point.is_a?(Integer) && point.between?(0, MAX_MS) } &&
      range[0] < range[1]
  end
  private_class_method :valid_range?

  def initialize(id, ranges)
    @id = id
    @ranges = PlaybackCoverage.union(ranges)
  end

  def consistent_with?(consumption)
    return false unless consumption && consumption.id == id

    # The browser floors each wall-clock sample and tolerates scheduling
    # jitter. A modest proportional allowance preserves legitimate 2x play;
    # an empty measurement cannot claim coverage.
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

    intervals = ranges.filter_map { |start, finish| [start, [finish, milliseconds].min] if start < milliseconds }
    PlaybackCoverage.new(id: id, ranges: intervals, duration_ms: milliseconds, revision: MediaFileRevision.of(item).artifact_key)
  end
end
