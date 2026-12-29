require "test_helper"
require "tmpdir"

class CatalogSagaEditorialTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  FakeModel = Struct.new(:response, :enabled, :calls, keyword_init: true) do
    def enabled? = enabled
    def generate(prompt:, schema:, seed:)
      self.calls += 1
      raise CodexSagaModel::Unavailable if response == :failure
      response
    end
  end

  setup do
    @old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @old_model = ENV["MELOTRON_SAGA_CODEX_SOCKET"]
    @root = Dir.mktmpdir("saga-editorial")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = "/tmp/saga-fake-test.sock"
    @source = MediaSource.new
    %w[
      Anime/Orbit/S01E01.mp4
      Anime/Orbit/Películas/Film.mp4
      Anime/Orbit/OAD/Special.mp4
      Anime/Orbit/Extra/Opening.mp4
    ].each { |path| add_file(path) }
    LibraryScan.new(@source).call
    @saga = CatalogSaga.in_source_key(@source.key).sole
    clear_enqueued_jobs
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_source
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = @old_model
    FileUtils.rm_rf(@root)
  end

  test "the actual editorial input passes the Codex bridge contract and stores only a bounded result" do
    transport = Object.new
    calls = []
    transport.define_singleton_method(:generate) do |envelope|
      calls << envelope
      inventory = envelope.fetch("inventory")
      { "summary" => "Ficha validada por el puente de prueba.", "cover" => nil,
        "works" => inventory.fetch("works").map { |row| row.slice("ref", "role") } }
    end
    model = CodexSagaModel.new(path: "/tmp/saga-fake-test.sock", transport: transport)
    CatalogSagaEditorial.new(@saga, model: model).generate(@saga.request_token)

    assert_equal 1, calls.size
    assert_equal "saga_editorial", calls.first.fetch("kind")
    refute_includes calls.first.to_json, @root
    refute_includes calls.first.to_json, "relative_path"
    assert_equal "completed", @saga.reload.generation_state
    assert_equal "Ficha validada por el puente de prueba.", @saga.summary
  end

  test "verified Wikidata and local set members use fixed editorial provenance without leaking raw relation keys" do
    @saga.members.find_by!(role: "series").update!(evidence: "wikidata:Q17164884")
    @saga.members.find_by!(role: "movie").update!(evidence: "nfo:#{"a" * 64}")
    transport = Object.new
    calls = []
    transport.define_singleton_method(:generate) do |envelope|
      calls << envelope
      inventory = envelope.fetch("inventory")
      { "summary" => "Ficha de procedencias verificadas.", "cover" => nil,
        "works" => inventory.fetch("works").map { |row| row.slice("ref", "role") } }
    end
    model = CodexSagaModel.new(path: "/tmp/saga-fake-test.sock", transport: transport)
    CatalogSagaEditorial.new(@saga, model: model).generate(@saga.request_token)

    assert_equal 1, calls.size
    works = calls.sole.fetch("inventory").fetch("works")
    assert_equal "verified_wikidata_franchise", works.find { |row| row["role"] == "series" }.fetch("evidence")
    assert_equal "declared_nfo_movie_set", works.find { |row| row["role"] == "movie" }.fetch("evidence")
    refute_includes calls.sole.to_json, "Q17164884"
    refute_includes calls.sole.to_json, "a" * 64
    assert_equal "completed", @saga.reload.generation_state
    assert_equal "wikidata:Q17164884", @saga.members.find_by!(role: "series").evidence
  end

  test "malformed or role-incompatible relation evidence fails before transport" do
    member = @saga.members.find_by!(role: "movie")
    transport = Object.new
    calls = []
    transport.define_singleton_method(:generate) { |request| calls << request }
    model = CodexSagaModel.new(path: "/tmp/saga-fake-test.sock", transport: transport)
    ["wikidata:Q0", "wikidata:Q1 extra", "nfo:private-set-label", "nfo:#{"A" * 64}"].each do |bad|
      member.update!(evidence: bad)
      token = @saga.request_generation!(force: true)
      CatalogSagaEditorial.new(@saga, model: model).generate(token)
      assert_equal "unavailable", @saga.reload.generation_error
    end
    @saga.members.find_by!(role: "series").update!(evidence: "nfo:#{"a" * 64}")
    member.update!(evidence: "same_root_movie")
    CatalogSagaEditorial.new(@saga, model: model).generate(@saga.request_generation!(force: true))
    assert_equal "unavailable", @saga.reload.generation_error
    assert_empty calls
  end

  test "a valid bounded agent proposal persists while invalid and unavailable responses preserve the last valid entry" do
    response = proposal("Saga de prueba con una serie, una película y un OAD.")
    fake = FakeModel.new(response: response, enabled: true, calls: 0)
    CatalogSagaEditorial.new(@saga, model: fake).generate(@saga.request_token)
    assert_equal 1, fake.calls
    assert_equal "completed", @saga.reload.generation_state
    assert_equal response["summary"], @saga.summary
    assert_equal response["works"].map { |work| work["ref"] }, @saga.editorial_order
    assert_equal 5, @saga.members.count

    invalid = response.deep_dup
    invalid["works"][0] = { "ref" => "item:999999", "role" => nil }
    fake.response = invalid
    CatalogSagaEditorial.new(@saga, model: fake).generate(@saga.request_generation!(force: true))
    assert_equal "failed", @saga.reload.generation_state
    assert_equal "invalid_response", @saga.generation_error
    assert_equal response["summary"], @saga.summary
    assert_equal 5, @saga.members.count

    fake.response = :failure
    CatalogSagaEditorial.new(@saga, model: fake).generate(@saga.request_generation!(force: true))
    assert_equal "unavailable", @saga.reload.generation_error
    assert_equal response["summary"], @saga.summary
    assert_equal 3, fake.calls
    CatalogSagaEditorial.new(@saga, model: fake).generate(@saga.request_token)
    assert_equal 3, fake.calls
  end

  test "a superseded request cannot call or overwrite; manual corrections survive regeneration and missing files" do
    old_token = @saga.request_token
    movie = @saga.members.find_by!(role: "movie")
    CatalogSagaEdit.new(@saga, {
      title: "Mi saga", summary: "Resumen confirmado", exclude: [movie.reference]
    }).save!
    add_file("Anime/Orbit/Películas/Film2.mp4")
    LibraryScan.new(@source).call
    @saga.reload
    fake = FakeModel.new(response: proposal("Ficha editorial nueva."), enabled: true, calls: 0)
    CatalogSagaEditorial.new(@saga, model: fake).generate(old_token)
    assert_equal 0, fake.calls
    CatalogSagaEditorial.new(@saga, model: fake).generate(@saga.request_token)
    assert_equal 1, fake.calls
    assert_equal "completed", @saga.reload.generation_state
    assert_equal "Mi saga", @saga.display_title
    assert_equal "Resumen confirmado", @saga.display_summary
    assert_equal "excluded", movie.reload.decision
    assert_equal 6, @saga.members.count
    refute_includes @saga.visible_members.map(&:reference), movie.reference

    File.delete(File.join(@root, "Anime/Orbit/Películas/Film2.mp4"))
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) { LibraryScan.new(@source).call }
    assert_equal 6, @saga.reload.members.count
    refute_includes @saga.visible_members.map { |m| m.entry.relative_path }, "Anime/Orbit/Películas/Film2.mp4"
  end

  test "disabled model never consumes inference and an interrupted request is not retried infinitely" do
    fake = FakeModel.new(response: proposal("Local."), enabled: false, calls: 0)
    CatalogSagaEditorial.new(@saga, model: fake).generate(@saga.request_token)
    assert_equal "disabled", @saga.reload.generation_state
    assert_equal 0, fake.calls

    @saga.request_generation!(force: true)
    @saga.update!(generation_state: "running", started_at: 20.minutes.ago)
    RecoverCatalogSagasJob.perform_now
    assert_equal "failed", @saga.reload.generation_state
    assert_equal "interrupted", @saga.generation_error
    assert_equal 0, fake.calls
  end

  test "queue recovery is bounded and a fabricated cover or markup never becomes a valid entry" do
    fake = FakeModel.new(response: proposal("<b>Texto inyectado</b>"), enabled: true, calls: 0)
    CatalogSagaEditorial.new(@saga, model: fake).generate(@saga.request_token)
    assert_equal "invalid_response", @saga.reload.generation_error
    assert_nil @saga.summary

    fake.response = proposal("Texto plano.").merge("cover" => @saga.members.find_by!(role: "series").reference)
    CatalogSagaEditorial.new(@saga, model: fake).generate(@saga.request_generation!(force: true))
    assert_equal "invalid_response", @saga.reload.generation_error
    assert_nil @saga.cover_reference

    @saga.update!(generation_state: "pending", requested_at: 20.minutes.ago, enqueued_at: 20.minutes.ago, enqueue_attempts: 3)
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) { RecoverCatalogSagasJob.perform_now }
    assert_equal "failed", @saga.reload.generation_state
    assert_equal "enqueue", @saga.generation_error
  end

  private

  def proposal(summary)
    works = CatalogSagaEditorialInput.new(@saga.reload).works
    { "summary" => summary, "cover" => nil, "works" => works.reverse.map { |work| { "ref" => work.reference, "role" => work.role } } }
  end

  def add_file(relative)
    path = Pathname(@root).join(relative)
    path.dirname.mkpath
    path.write("synthetic")
  end
end
