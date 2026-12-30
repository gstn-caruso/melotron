require "test_helper"

class CatalogSagaContextInputTest < ActiveSupport::TestCase
  setup do
    source = MediaSource.new.key
    @saga = CatalogSaga.create!(source_key: source, title: "Island stories", root_path: "Island stories")
    @series = MediaCollection.create!(source_key: source, title: "First series", kind: "series",
      relative_path: "Series", category: "Series", search_text: "series", scan_token: "test",
      description: "Una familia de exploradores busca un hogar en una isla remota mientras descubre sus tradiciones.")
    @film = MediaItem.create!(source_key: source, title: "Second film", kind: "movie",
      relative_path: "Film.mp4", category: "Películas", search_text: "film", scan_token: "test", byte_size: 5, file_modified_at: Time.current)
    @saga.members.create!(media_collection: @series, role: "series", evidence: "manual")
    @saga.members.create!(media_item: @film, role: "movie", evidence: "manual")
    @ref = "collection:#{@series.id}"
    @base = CatalogSagaEditorialInput.new(@saga)
  end

  test "context draft accepts longer factual saga and only one short series summary in same response" do
    input = CatalogSagaContextInput.new(@saga, series_refs: [@ref])
    assert input.supported?
    refute_equal @base.signature, input.signature
    assert_equal [@ref], input.inventory.fetch(:series_overview_inputs).map { |item| item.fetch("ref") }
    assert_equal @series.description, input.inventory.fetch(:series_overview_inputs).sole.fetch("synopsis")
    text = "Una descripción contextual de prueba. " * 16 + "\n\n" + "Un segundo párrafo de prueba."
    response = { "summary" => text, "cover" => nil,
      "works" => [{ "ref" => @ref, "role" => "series" }, { "ref" => "item:#{@film.id}", "role" => "movie" }],
      "series_overviews" => [{ "ref" => @ref, "summary" => "Una familia de exploradores busca un hogar en una isla remota." }] }
    assert_operator text.length, :>, 600
    normalized = input.normalize(response)
    assert_equal text.strip, normalized.fetch(:summary)
    assert_equal SeriesSynopsis.new(@series).signature, normalized.fetch(:series_overviews).fetch(@ref).fetch(:signature)
    assert_nil @base.normalize(response.except("series_overviews"))
    assert_nil input.normalize(response.merge("series_overviews" => [{ "ref" => "collection:999", "summary" => "Inventada." }]))
    assert_nil input.normalize(response.merge("series_overviews" => [{ "ref" => @ref, "summary" => "x" * 401 }]))
    assert_nil input.normalize(response.merge("summary" => "x" * 901))
    assert_nil input.normalize(response.merge("summary" => "Uno\n\nDos\n\nTres"))
  end

  test "non-pilot or manually described series cannot enter the editorial request" do
    input = CatalogSagaContextInput.new(@saga, series_refs: ["collection:999"])
    assert_empty input.inventory.fetch(:series_overview_inputs)
    @series.update!(manual_metadata: { "synopsis" => "Manual description" })
    input = CatalogSagaContextInput.new(@saga.reload, series_refs: [@ref])
    assert_empty input.inventory.fetch(:series_overview_inputs)
  end
end
