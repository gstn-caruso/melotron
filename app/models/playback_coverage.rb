# Value of the distinct media time reproduced against a known file duration.
# Combining coverage returns a new value; persistence belongs to MediaActivity.
class PlaybackCoverage
  MAX_RANGES = 128

  attr_reader :id, :ranges, :duration_ms, :revision

  def self.union(ranges)
    ranges.sort.each_with_object([]) do |(start, finish), result|
      if result.last && start <= result.last[1]
        result.last[1] = [result.last[1], finish].max
      else
        result << [start, finish]
      end
    end.sort_by { |start, finish| [start - finish, start] }.first(MAX_RANGES).sort
  end

  def initialize(id:, ranges:, duration_ms:, revision:)
    @id = id.dup.freeze
    @ranges = self.class.union(ranges).map(&:freeze).freeze
    @duration_ms = duration_ms
    @revision = revision.dup.freeze
    freeze
  end

  def complete?
    ranges.sum { |start, finish| finish - start } * 4 >= duration_ms * 3
  end

  def continuing_from(saved, previous_position:, position:, completed:)
    return self unless saved["revision"] == revision

    previous = self.class.new(id: saved.fetch("session"), ranges: saved.fetch("ranges", []),
      duration_ms: duration_ms, revision: revision)
    same_playback = previous.id == id
    resumed = !completed && !previous.complete? && starts_near?(previous_position, position)
    return self unless same_playback || resumed

    self.class.new(id: id, ranges: previous.ranges + ranges, duration_ms: duration_ms, revision: revision)
  end

  def to_h
    { "session" => id, "revision" => revision, "ranges" => ranges }
  end

  private

  def starts_near?(previous_position, position)
    first_position = ranges.first&.first || position * 1000
    (first_position - previous_position * 1000).abs <= 2000
  end
end
