require "test_helper"

class SeriesSynopsisTest < ActiveSupport::TestCase
  setup do
    @series = MediaCollection.create!(source_key: MediaSource.new.key, kind: "series", title: "Synthetic title",
      year: 2000, relative_path: "Synthetic title", category: "Series", search_text: "synthetic", scan_token: "test",
      description: "Una familia de exploradores busca un hogar en una isla remota mientras descubre sus tradiciones.")
    @input = SeriesSynopsis.new(@series)
  end

  test "stores a short description as a derived fact without overwriting original or manual control" do
    text = "Una familia de exploradores busca un hogar en una isla remota."
    original = @series.description
    assert @input.publish(text, expected_signature: @input.signature)
    assert_equal text, @series.reload.display_synopsis.fetch("text")
    assert_equal original, @series.original_synopsis.fetch("text")
    assert_equal "gpt-6-luna", @series.editorial_overview.fetch("model")
    @series.update!(manual_metadata: { "synopsis" => "Manual description" })
    assert_equal "Manual description", @series.reload.display_synopsis.fetch("text")
    refute SeriesSynopsis.new(@series).publish(text, expected_signature: @input.signature)
    @series.update!(manual_metadata: { "synopsis" => "" })
    assert_nil @series.reload.display_synopsis
  end

  test "changing evidence prevents stale publication but keeps last valid summary until new version" do
    prior = "Una familia de exploradores busca un nuevo hogar."
    assert @input.publish(prior, expected_signature: @input.signature)
    requested = @input.signature
    @series.update!(description: "La familia se establece en una isla remota y aprende sus tradiciones.")
    refute @input.publish("Another summary", expected_signature: requested)
    assert_equal prior, @series.reload.display_synopsis.fetch("text")
    @series.update!(imdb_id: "tt1234567")
    assert_equal @series.description, @series.reload.display_synopsis.fetch("text")
  end

  test "weak evidence or malformed response never replaces synopsis" do
    refute @input.publish("<script>bad</script>", expected_signature: @input.signature)
    refute @input.publish("x" * 401, expected_signature: @input.signature)
    @series.update!(description: "Unknown.")
    refute @input.supported?
    assert_equal "Unknown.", @series.reload.display_synopsis.fetch("text")
    assert_nil @series.editorial_overview
  end
end
