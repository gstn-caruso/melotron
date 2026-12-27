require "test_helper"
require "tmpdir"

class WeeklyCurationTest < ActiveSupport::TestCase
  class ExampleModel
    attr_reader :prompt, :schema, :seed

    def initialize(response:)
      @response = response
    end

    def enabled?
      true
    end

    def generate(prompt:, schema:, seed:)
      @prompt = prompt
      @schema = schema
      @seed = seed
      @response
    end
  end

  test "weekly generation keeps only valid unique selections in the first three shelves" do
    Dir.mktmpdir("weekly-catalog") do |root|
      path = Pathname.new(root).join("Películas", "Faro (1972).mp4")
      path.dirname.mkpath
      path.write("synthetic")
      source = MediaSource.new(location: root)
      LibraryScan.new(source).call
      movie_id = MediaItem.in_source(source).sole.id
      key = "m#{movie_id}"
      model = ExampleModel.new(response: { "shelves" => [
        { "title" => "  ", "ids" => [key] },
        { "title" => "Clasicos", "ids" => [key, key, "m999999"] },
        { "title" => "Repetidos", "ids" => [key] },
        { "title" => "Fuera del límite", "ids" => [key] }
      ] })
      week = Date.new(2026, 12, 21)
      curation = WeeklyCuration.new(Profile.create!(name: "Weekly"), source, week: week, model: model)

      assert_equal [{ "title" => "Clasicos", "ids" => [key] }], curation.generate
      assert_includes model.prompt, %("id":"#{key}")
      assert_includes model.prompt, %("title":"Faro")
      assert_equal week.jd, model.seed
      assert_equal 3, model.schema.dig(:properties, :shelves, :maxItems)
    end
  end

  test "cloud model names are refused before requesting an external service" do
    model = LocalWeeklyModel.new(name: "example-cloud")

    assert_raises(LocalWeeklyModel::Unavailable) do
      model.generate(prompt: "synthetic", schema: WeeklyShelfContract.schema, seed: 1)
    end
  end
end
