require "test_helper"

class WeeklyShelfContractTest < ActiveSupport::TestCase
  test "response limits and duplicate IDs are enforced across shelves without an inference call" do
    entries = (1..12).map { |id| MediaItem.new(id: id, title: "Movie #{id}", kind: "movie") }
    contract = WeeklyShelfContract.new(entries)
    long_title = "A" * 100
    rows = { "shelves" => [
      { "title" => long_title, "ids" => ["m999", "m1", "m1", *(2..10).map { |id| "m#{id}" }] },
      { "title" => "Another", "ids" => ["m1", "m9", "m10"] },
      { "title" => "Last", "ids" => ["m11"] },
      { "title" => "Beyond limit", "ids" => ["m12"] }
    ] }

    assert_equal [
      { "title" => long_title.truncate(65), "ids" => (1..8).map { |id| "m#{id}" } },
      { "title" => "Another", "ids" => %w[m9 m10] },
      { "title" => "Last", "ids" => ["m11"] }
    ], contract.normalize(rows)
  end

  test "partial responses with invalid titles or absent IDs are not persisted as shelves" do
    contract = WeeklyShelfContract.new([MediaItem.new(id: 1, title: "Example", kind: "movie")])

    assert_empty contract.normalize({})
    assert_empty contract.normalize("shelves" => [nil, { "title" => "Example" }, { "title" => 123, "ids" => ["m1"] }])
    assert_equal [{ "title" => "Example", "ids" => ["m1"] }],
      contract.normalize("shelves" => [{ "title" => " Example ", "ids" => ["m1", 2] }])
  end
end
