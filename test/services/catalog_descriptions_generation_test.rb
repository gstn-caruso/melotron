require "test_helper"

class CatalogDescriptionsGenerationTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  Model = Struct.new(:result, :calls) do
    def enabled? = true
    def generate_context(**input)
      calls << [:context, input]
      result.respond_to?(:call) ? result.call : result
    end
    def generate(**input)
      calls << [:legacy, input]
      result
    end
  end

  setup do
    source = MediaSource.new.key
    @saga = CatalogSaga.create!(source_key: source, title: "Island stories", root_path: "Island stories", summary: "Prior saga description.")
    @series = MediaCollection.create!(source_key: source, title: "First series", kind: "series",
      relative_path: "Series", category: "Series", search_text: "series", scan_token: "test",
      description: "Una familia de exploradores busca un hogar en una isla remota mientras descubre sus tradiciones.")
    @film = MediaItem.create!(source_key: source, title: "Second film", kind: "movie",
      relative_path: "Film.mp4", category: "Películas", search_text: "film", scan_token: "test", byte_size: 5, file_modified_at: Time.current)
    @saga.members.create!(media_collection: @series, role: "series", evidence: "manual")
    @saga.members.create!(media_item: @film, role: "movie", evidence: "manual")
    @ref = "collection:#{@series.id}"
    @saga_ref = "saga:#{@saga.id}"
    @previous = %w[MELOTRON_LUNA_CONTEXT_ENABLED MELOTRON_LUNA_CONTEXT_PILOT MELOTRON_SAGA_CODEX_SOCKET MELOTRON_BRIEF_SYNOPSIS_ENABLED].to_h { |key| [key, ENV[key]] }
    ENV["MELOTRON_LUNA_CONTEXT_ENABLED"] = "1"
    ENV["MELOTRON_LUNA_CONTEXT_PILOT"] = [@saga_ref, @ref].join(",")
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = "/tmp/no-real-transport.sock"
  end

  teardown { @previous.each { |key, value| ENV[key] = value } }

  test "one contextual saga request publishes longer description and short series summary together" do
    token = @saga.request_generation!(enabled: true)
    model = Model.new(context_result, [])
    assert CatalogSagaEditorial.new(@saga, model: model).generate(token)
    assert_equal :context, model.calls.sole.first
    assert_equal @saga_ref, model.calls.sole.last.fetch(:reference)
    assert_equal long_description.strip, @saga.reload.summary
    assert_equal short_description, @series.reload.display_synopsis.fetch("text")
    refute CatalogDescriptionsPolicy.standalone_allowed?(@series)
    assert_nil @saga.request_generation!(enabled: true)
  end

  test "accepted contextual Luna series publication queues the local brief without another model request" do
    ENV["MELOTRON_BRIEF_SYNOPSIS_ENABLED"] = "1"
    token = @saga.request_generation!(enabled: true)
    model = Model.new(context_result, [])
    assert_enqueued_with(job: PrepareBriefSynopsisJob, args: [@series.source_key, @ref]) do
      assert CatalogSagaEditorial.new(@saga, model: model).generate(token)
    end
    perform_enqueued_jobs(only: PrepareBriefSynopsisJob)
    assert_equal short_description, @series.reload.brief_synopses.fetch("es").fetch("text")
    assert_equal 1, model.calls.size
  end

  test "only one authorized saga owns a shared series description" do
    second_saga = CatalogSaga.create!(source_key: @saga.source_key, title: "Second context", root_path: "Second context")
    second_saga.members.create!(media_collection: @series, role: "series", evidence: "manual")
    second_saga.members.create!(media_item: @film, role: "movie", evidence: "manual")
    ENV["MELOTRON_LUNA_CONTEXT_PILOT"] = [@saga_ref, "saga:#{second_saga.id}", @ref].join(",")
    first = CatalogDescriptionsPolicy.context_input(@saga)
    second = CatalogDescriptionsPolicy.context_input(second_saga)
    assert_equal [@ref], first.inventory.fetch(:series_overview_inputs).map { |item| item["ref"] }
    assert_empty second.inventory.fetch(:series_overview_inputs)
    refute CatalogDescriptionsPolicy.standalone_allowed?(@series)
  end

  test "pending v1 token survives enabling pilot and finishes without v2 call" do
    ENV["MELOTRON_LUNA_CONTEXT_ENABLED"] = "0"
    token = @saga.request_generation!(enabled: true)
    old_signature = @saga.input_signature
    ENV["MELOTRON_LUNA_CONTEXT_ENABLED"] = "1"
    assert_nil @saga.request_generation!(enabled: true)
    assert_equal old_signature, @saga.reload.input_signature
    model = Model.new(context_result.except("series_overviews").merge("summary" => "Old description."), [])
    assert CatalogSagaEditorial.new(@saga, model: model).generate(token)
    assert_equal :legacy, model.calls.sole.first
    assert_equal "Old description.", @saga.reload.summary
    assert_nil @series.reload.editorial_overview
  end

  test "series identity correction requests a new context even with unchanged textual facts" do
    @series.update!(imdb_id: "tt1234567")
    token = @saga.request_generation!(enabled: true)
    model = Model.new(context_result, [])
    assert CatalogSagaEditorial.new(@saga, model: model).generate(token)
    previous = @saga.input_signature
    @series.update!(imdb_id: "tt2345678")
    assert_equal @series.description, @series.reload.display_synopsis.fetch("text")
    token = @saga.reload.request_generation!(enabled: true)
    assert token
    refute_equal previous, @saga.reload.input_signature
    assert CatalogSagaEditorial.new(@saga, model: model).generate(token)
    assert_equal short_description, @series.reload.display_synopsis.fetch("text")
  end

  test "disabling context preserves pending request and never re-requests legacy for same membership" do
    token = @saga.request_generation!(enabled: true)
    previous = @saga.input_signature
    ENV["MELOTRON_LUNA_CONTEXT_ENABLED"] = "0"
    assert_nil @saga.request_generation!(enabled: true)
    assert_equal previous, @saga.reload.input_signature
    model = Model.new(context_result, [])
    refute CatalogSagaEditorial.new(@saga, model: model).generate(token)
    assert_empty model.calls
    assert_equal "failed", @saga.reload.generation_state
    assert_nil @saga.request_generation!(enabled: true)
    assert_equal previous, @saga.reload.input_signature
    new_film = MediaItem.create!(source_key: @film.source_key, title: "Third", kind: "movie",
      relative_path: "Third.mp4", category: "Películas", search_text: "third", scan_token: "test", byte_size: 5, file_modified_at: Time.current)
    @saga.members.create!(media_item: new_film, role: "movie", evidence: "manual")
    assert @saga.reload.request_generation!(enabled: true)
    assert_equal CatalogSagaEditorialInput.new(@saga).signature, @saga.input_signature
  end

  test "completed context does not switch to legacy when removed from pilot without membership change" do
    token = @saga.request_generation!(enabled: true)
    model = Model.new(context_result, [])
    assert CatalogSagaEditorial.new(@saga, model: model).generate(token)
    previous = @saga.input_signature
    ENV["MELOTRON_LUNA_CONTEXT_PILOT"] = @ref
    assert_nil @saga.request_generation!(enabled: true)
    assert_equal previous, @saga.reload.input_signature
    assert_equal "completed", @saga.generation_state
    assert @saga.request_generation!(force: true, enabled: true)
    assert_equal CatalogSagaEditorialInput.new(@saga).signature, @saga.input_signature
  end

  test "changed series input during model response prevents any saga or series publication" do
    token = @saga.request_generation!(enabled: true)
    model = Model.new(-> { @series.update!(description: "A different premise supplied while the request was in flight."); context_result }, [])
    refute CatalogSagaEditorial.new(@saga, model: model).generate(token)
    assert_equal "Prior saga description.", @saga.reload.summary
    assert_equal "failed", @saga.generation_state
    assert_nil @series.reload.editorial_overview
  end

  test "database failure on the second series rolls back first series and saga publication together" do
    other = MediaCollection.create!(source_key: @series.source_key, title: "Second series", kind: "series",
      relative_path: "Second series", category: "Series", search_text: "second", scan_token: "test",
      description: "Un grupo de músicos viaja por la región y descubre nuevas tradiciones y canciones.")
    @saga.members.create!(media_collection: other, role: "series", evidence: "manual")
    second_ref = "collection:#{other.id}"
    ENV["MELOTRON_LUNA_CONTEXT_PILOT"] = [@saga_ref, @ref, second_ref].join(",")
    token = @saga.request_generation!(enabled: true)
    response = context_result.dup
    response["works"] = response["works"] + [{ "ref" => second_ref, "role" => "series" }]
    response["series_overviews"] = response["series_overviews"] + [{ "ref" => second_ref, "summary" => "Un grupo de músicos viaja por la región." }]
    model = Model.new(response, [])
    connection = MediaCollection.connection
    connection.execute("CREATE TEMP TRIGGER fail_second_synopsis BEFORE UPDATE OF editorial_overview ON media_collections WHEN NEW.id = #{other.id} BEGIN SELECT RAISE(ABORT, 'fixture failure'); END")
    assert_raises(ActiveRecord::StatementInvalid) { CatalogSagaEditorial.new(@saga, model: model).generate(token) }
    assert_equal "Prior saga description.", @saga.reload.summary
    assert_nil @series.reload.editorial_overview
    assert_nil other.reload.editorial_overview
  ensure
    connection&.execute("DROP TRIGGER IF EXISTS fail_second_synopsis")
  end

  test "standalone pilot requires distinct authorized series and never repeats completed signature" do
    ENV["MELOTRON_LUNA_CONTEXT_PILOT"] = @ref
    synopsis = SeriesSynopsis.new(@series)
    assert CatalogDescriptionsPolicy.standalone_allowed?(@series)
    token = synopsis.request
    assert token
    model = Model.new({ "summary" => short_description }, [])
    assert SeriesSynopsisGeneration.new(@series, model: model).call(token)
    assert_equal short_description, @series.reload.display_synopsis.fetch("text")
    assert_equal :context, model.calls.sole.first
    assert_nil synopsis.request
    @series.update!(description: "Updated source synopsis: la familia descubre nuevas tradiciones de la isla.")
    token = synopsis.request
    assert token
    model.result = { "summary" => "<script>bad</script>" }
    refute SeriesSynopsisGeneration.new(@series, model: model).call(token)
    assert_equal short_description, @series.reload.display_synopsis.fetch("text")
    assert_nil synopsis.request
  end

  private

  def short_description = "Una familia de exploradores busca un hogar en una isla remota."
  def long_description = "Una descripción contextual de prueba. " * 16 + "\n\nUn segundo párrafo."
  def context_result
    { "summary" => long_description, "cover" => nil, "works" => [{ "ref" => @ref, "role" => "series" },
      { "ref" => "item:#{@film.id}", "role" => "movie" }], "series_overviews" => [{ "ref" => @ref, "summary" => short_description }] }
  end
end
