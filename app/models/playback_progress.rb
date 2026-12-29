# Value of the distinct media time reproduced against a known file duration.
# Combining coverage returns a new value; persistence belongs to MediaActivity.
class PlaybackProgress
  MAX_RANGES = 128

  attr_reader :playback_id, :played_ranges, :duration_ms, :revision

  def self.merge_ranges(ranges)
    ranges.sort.each_with_object([]) do |(start, finish), result|
      if result.last && start <= result.last[1]
        result.last[1] = [result.last[1], finish].max
      else
        result << [start, finish]
      end
    end.sort_by { |start, finish| [start - finish, start] }.first(MAX_RANGES).sort
  end

  def initialize(playback_id:, played_ranges:, duration_ms:, revision:)
    @playback_id = playback_id.dup.freeze
    @played_ranges = self.class.merge_ranges(played_ranges).map(&:freeze).freeze
    @duration_ms = duration_ms
    @revision = revision.dup.freeze
    freeze
  end

  def played?
    played_ranges.any?
  end

  def complete?
    played_ranges.sum { |start, finish| finish - start } * 4 >= duration_ms * 3
  end

  def continuing_from(saved, previous_position:, position:, completed:)
    return self unless saved["revision"] == revision

    previous = self.class.new(playback_id: saved.fetch("session"), played_ranges: saved.fetch("ranges", []),
      duration_ms: duration_ms, revision: revision)
    same_playback = previous.playback_id == playback_id
    resumed = !completed && !previous.complete? && starts_near?(previous_position, position)
    return self unless same_playback || resumed

    self.class.new(playback_id: playback_id, played_ranges: previous.played_ranges + played_ranges, duration_ms: duration_ms, revision: revision)
  end

  def to_h
    { "session" => playback_id, "revision" => revision, "ranges" => played_ranges }
  end

  private

  def starts_near?(previous_position, position)
    first_position = played_ranges.first&.first || position * 1000
    (first_position - previous_position * 1000).abs <= 2000
  end
end
