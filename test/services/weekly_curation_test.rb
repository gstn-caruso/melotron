require "test_helper"
require "tmpdir"

class WeeklyCurationTest < ActiveSupport::TestCase
  class CurationWithExampleResponse < WeeklyCuration
    def ask_model(_prompt)
      { "shelves" => [
        { "title" => "  ", "ids" => ["m1"] },
        { "title" => "Clasicos", "ids" => [@example_id, @example_id, "m999999"] },
        { "title" => "Repetidos", "ids" => [@example_id] },
        { "title" => "Fuera del límite", "ids" => [@example_id] }
      ] }
    end

    attr_writer :example_id
  end

  test "weekly generation keeps only valid unique selections in the first three shelves" do
    previous_model = ENV["MELOTRON_OLLAMA_MODEL"]
    ENV["MELOTRON_OLLAMA_MODEL"] = "test-model"
    Dir.mktmpdir("weekly-catalog") do |root|
      path = Pathname.new(root).join("Películas", "Faro (1972).mp4")
      path.dirname.mkpath
      path.write("synthetic")
      source = MediaSource.new(location: root)
      LibraryScan.new(source).call
      movie_id = MediaItem.in_source(source).sole.id
      curation = CurationWithExampleResponse.new(Profile.create!(name: "Weekly"), source)
      curation.example_id = "m#{movie_id}"

      assert_equal [{ "title" => "Clasicos", "ids" => ["m#{movie_id}"] }], curation.generate
    end
  ensure
    ENV["MELOTRON_OLLAMA_MODEL"] = previous_model
  end
end
