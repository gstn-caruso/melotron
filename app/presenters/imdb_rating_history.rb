# A bounded view of actual daily observations; both axes are labelled, and gaps
# between observed dates use their real elapsed time.
class ImdbRatingHistory
  LIMIT = 365

  attr_reader :observations

  def self.for(title)
    id = title.imdb_history_id
    new(ImdbRatingObservation.for_title(id).order(observed_on: :desc).limit(LIMIT).to_a.reverse) if id
  end

  def initialize(observations)
    @observations = observations
  end

  def latest
    observations.last
  end

  def chart?
    observations.size >= 2
  end

  def first_date
    observations.first.observed_on
  end

  def last_date
    latest.observed_on
  end

  def minimum
    lower, upper = bounds
    lower == upper ? [lower - 1, 1].max : lower
  end

  def maximum
    lower, upper = bounds
    lower == upper ? [upper + 1, 10].min : upper
  end

  def points
    observations.map do |observation|
      x = 34 + 310 * (observation.observed_on - first_date).to_f / (last_date - first_date).to_f
      y = 94 - 80 * (observation.rating.to_f - minimum) / (maximum - minimum)
      "#{x.round(2)},#{y.round(2)}"
    end.join(" ")
  end

  private

  def bounds
    @bounds ||= observations.map(&:rating).minmax.then { |lower, upper| [lower.floor, upper.ceil] }
  end
end
