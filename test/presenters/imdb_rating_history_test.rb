require "test_helper"

class ImdbRatingHistoryPresenterTest < ActiveSupport::TestCase
  Point = Data.define(:observed_on, :rating)

  test "coordinates use elapsed days rather than evenly spaced observations" do
    history = ImdbRatingHistory.new([
      Point.new(Date.new(2026,12,20), 7.8),
      Point.new(Date.new(2026,12,21), 7.8),
      Point.new(Date.new(2026,12,30), 7.9)
    ])
    assert history.chart?
    assert_equal [7, 8], [history.minimum, history.maximum]
    coordinates = history.points.split.map { |pair| pair.split(",").map(&:to_f) }
    assert_equal [34.0, 65.0, 344.0], coordinates.map(&:first)
    assert_equal coordinates[0].last, coordinates[1].last
    assert_operator coordinates[2].last, :<, coordinates[1].last
  end

  test "unchanged ratings still have a finite labelled axis" do
    history = ImdbRatingHistory.new([
      Point.new(Date.new(2026,12,20), 10.0),
      Point.new(Date.new(2026,12,21), 10.0)
    ])
    assert_equal [9, 10], [history.minimum, history.maximum]
    assert_equal "34.0,14.0 344.0,14.0", history.points
    assert_not ImdbRatingHistory.new([]).chart?
  end
end
