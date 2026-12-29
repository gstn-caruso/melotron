require "test_helper"
require "tmpdir"

class CatalogSagaRelationshipsTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @source = MediaSource.new(location: "/synthetic-franchises")
  end

  test "a verified franchise links dispersed movies and series, leaving similarly named titles alone" do
    film = movie("An unlikely title", "tt1234501")
    sequel = movie("A different title", "tt1234502")
    show = MediaCollection.create!(source_key: @source.key, relative_path: "Series/An anthology", category: "Series",
      kind: "series", title: "An anthology", search_text: "anthology", scan_token: "fixture", imdb_id: "tt1234503")
    unrelated = movie("An unlikely title 2", "tt1234504")
    [film, sequel, show].each { |entry| franchise(entry) }

    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) do
      CatalogSagaRelationshipDiscovery.new(@source.key).incorporate([film])
    end
    saga = CatalogSaga.in_source_key(@source.key).sole
    assert_equal "Test franchise", saga.title
    assert_equal "wikidata:Q98765", saga.metadata_identity
    assert_equal [film, sequel, show].map(&:id).sort, saga.members.map(&:entry).map(&:id).sort
    refute_includes saga.members.map(&:entry), unrelated
    assert_equal %w[movie movie series], saga.members.pluck(:role).sort
    assert_equal ["wikidata:Q98765"], saga.members.pluck(:evidence).uniq
    assert_no_difference("CatalogSaga.count") do
      CatalogSagaRelationshipDiscovery.new(@source.key).incorporate([sequel])
    end
    assert_equal 3, saga.reload.members.count
  end

  test "preserves a physical saga ID and explicit exclusion across evidence changes" do
    film = movie("Uno", "tt1234501")
    sequel = movie("Dos", "tt1234502")
    third = movie("Tres", "tt1234503")
    [film, sequel, third].each { |entry| franchise(entry) }
    saga = CatalogSaga.create!(source_key: @source.key, title: "Manual", root_path: "Movies/Manual")
    saga.members.create!(media_item: film, role: "movie", evidence: "manual", decision: "included")
    saga.members.create!(media_item: sequel, role: "movie", evidence: "same_root_movie")
    discovery = CatalogSagaRelationshipDiscovery.new(@source.key)
    discovery.incorporate([third])
    assert_equal saga.id, CatalogSaga.in_source_key(@source.key).sole.id
    assert_equal "wikidata:Q98765", saga.reload.metadata_identity
    member = saga.members.find_by!(media_item: third)
    member.update!(decision: "excluded")
    third.record_catalog_metadata("wikidata", {})
    discovery.incorporate([third.reload])
    assert_equal "excluded", member.reload.decision
    assert_equal 3, saga.reload.members.count
  end

  test "rejects ambiguous competing groups, wrong identities, duplicate encodes and cross-source works" do
    first = movie("Uno", "tt1234501")
    second = movie("Dos", "tt1234502")
    [first, second].each { |film| franchise(film) }
    wrong = movie("Wrong", "tt1234503")
    franchise(wrong, imdb_id: "tt1234599")
    outsider = movie("Outside", "tt1234504", source: MediaSource.new(location: "/another-library"))
    franchise(outsider)
    duplicate = movie("Uno alternate", "tt1234501")
    franchise(duplicate)
    detection = CatalogSagaRelationshipDiscovery.new(@source.key)
    detection.incorporate([first])
    assert_empty CatalogSaga.in_source_key(@source.key)
    duplicate.update!(available: false)
    [first, second].each do |film|
      saga = CatalogSaga.create!(source_key: @source.key, root_path: "Movies/#{film.id}", title: film.title)
      saga.members.create!(media_item: film, role: "movie", evidence: "manual", decision: "included")
    end
    detection.incorporate([first])
    assert_equal 2, CatalogSaga.in_source_key(@source.key).count
    assert_empty CatalogSaga.in_source_key(@source.key).where.not(metadata_identity: nil)
  end

  test "removes only inferred membership when the authoritative identity changes" do
    first = movie("Uno", "tt1234501")
    second = movie("Dos", "tt1234502")
    [first, second].each { |film| franchise(film) }
    detection = CatalogSagaRelationshipDiscovery.new(@source.key)
    detection.incorporate([first, second])
    saga = CatalogSaga.in_source_key(@source.key).sole
    first.update!(imdb_id: "tt9999999")
    detection.incorporate([first.reload])
    assert_equal [second.id], saga.members.reset.pluck(:media_item_id)
    assert_equal saga.id, CatalogSaga.in_source_key(@source.key).sole.id
  end

  test "scan follows stable cursor and incorporates only changed groups" do
    first = movie("Uno", "tt1234501")
    second = movie("Dos", "tt1234502")
    third = movie("Tres", "tt1234503")
    [first, second].each { |film| franchise(film) }
    discovery = CatalogSagaRelationshipDiscovery.new(@source.key)
    cursor = discovery.scan(limit: 1)
    assert_equal "movie:#{first.id}", cursor
    saga = CatalogSaga.in_source_key(@source.key).sole
    token = saga.request_token
    assert_equal "movie:#{second.id}", discovery.scan(limit: 1, after: cursor)
    assert_equal token, saga.reload.request_token
    assert_nil discovery.scan(limit: 1, after: "movie:#{second.id}")
    assert_equal 2, saga.members.count
    franchise(third)
    discovery.incorporate([third.reload])
    assert_equal saga.id, CatalogSaga.in_source_key(@source.key).sole.id
    assert_equal 3, saga.reload.members.count
    refute_equal token, saga.request_token
  end

  test "NFO sets are recognized by the real library scan and new members update only their saga" do
    Dir.mktmpdir do |directory|
      source = MediaSource.new(location: directory)
      add_movie = lambda do |name, set|
        root = Pathname(directory).join("Movies", name)
        root.mkpath
        root.join("movie.mp4").write("synthetic")
        root.join("movie.nfo").write("<movie><title>#{name}</title><set><name>#{set}</name></set></movie>")
      end
      add_movie.call("One", "Explicit Collection")
      add_movie.call("Two", "Explicit Collection")
      add_movie.call("One 2", "Another Collection")
      LibraryScan.new(source).call
      saga = CatalogSaga.in_source_key(source.key).sole
      assert_equal "Explicit Collection", saga.title
      assert_equal %w[One Two], saga.members.map { |member| member.entry.title }.sort
      token = saga.request_token
      LibraryScan.new(source).call
      assert_equal token, saga.reload.request_token
      add_movie.call("Three", "Explicit Collection")
      LibraryScan.new(source).call
      assert_equal saga.id, CatalogSaga.in_source_key(source.key).sole.id
      assert_equal %w[One Three Two], saga.reload.members.map { |member| member.entry.title }.sort
      refute_equal token, saga.request_token
    end
  end

  test "the real Wikidata adapter accepts explicit typed relationships and abstains on conflicting claims" do
    film = movie("One", "tt1234501")
    sequence = movie("Two", "tt1234502")
    uncertain = movie("Other", "tt1234503")
    rows = [[film, "Q98765"], [sequence, "Q98765"], [uncertain, "Q98765"], [uncertain, "Q98766"]].map do |entry, group|
      { "localId" => entry.id.to_s, "film" => "https://www.wikidata.org/entity/Q#{entry.id + 100}", "imdb" => entry.imdb_id,
        "field" => "franchise", "value" => "https://www.wikidata.org/entity/#{group}", "valueLabel" => "Test franchise" }
        .transform_values { |value| { "value" => value } }
    end
    fake = Object.new
    fake.define_singleton_method(:get) do |_url, **params|
      raise "missing explicit provider relation" unless params.fetch(:query).include?("wdt:P8345") && params.fetch(:query).include?("wd:Q196600")
      { "results" => { "bindings" => rows } }
    end
    data = MovieCatalogMetadata.new(fake).wikidata([film, sequence, uncertain])
    assert_equal({ "id" => "Q98765", "title" => "Test franchise" }, data.fetch(film.id).fetch("franchise"))
    refute data.fetch(uncertain.id).key?("franchise")
    [film, sequence, uncertain].each { |entry| entry.record_catalog_metadata("wikidata", data.fetch(entry.id)) }
    CatalogSagaRelationshipDiscovery.new(@source.key).incorporate([film.reload, sequence.reload, uncertain.reload])
    assert_equal [film.id, sequence.id].sort, CatalogSaga.in_source_key(@source.key).sole.members.pluck(:media_item_id).sort
  end

  test "preview and the initial job read persisted evidence only and do not request editorial generation" do
    first = movie("Uno", "tt1234501")
    second = movie("Dos", "tt1234502")
    [first, second].each { |film| franchise(film) }
    assert_no_difference("CatalogSaga.count") do
      assert_no_enqueued_jobs do
        preview = CatalogSagaRelationshipDiscovery.new(@source.key).preview(limit: 1)
        assert_equal({ inspected: 1, candidates: 1, candidate_groups: 1, eligible_imdb: 1, next_cursor: "movie:#{first.id}" }, preview)
      end
    end
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    original_socket = ENV["MELOTRON_SAGA_CODEX_SOCKET"]
    ENV["MELOTRON_MEDIA_SOURCE"] = "/synthetic-franchises"
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = "/tmp/fake-never-used-saga.sock"
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) do
      DiscoverCatalogSagaRelationshipsJob.perform_now(@source.key)
    end
    saga = CatalogSaga.in_source_key(@source.key).sole
    assert_equal "disabled", saga.generation_state
    assert_equal 2, saga.members.count
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = original_socket
  end

  test "targeted enrichment respects budget and durable cooldown and preserves general metadata with no editorial calls" do
    first = movie("Uno", "tt1234501")
    second = movie("Dos", "tt1234502")
    third = movie("Tres", "tt1234503")
    first.record_catalog_metadata("wikidata", { "imdb_id" => first.imdb_id, "credits" => { "director" => [{ "name" => "Example" }] } })
    original = first.reload.catalog_metadata_snapshot.source("wikidata")
    now = Time.current
    calls = []
    fake = Object.new
    fake.define_singleton_method(:franchises) do |ids|
      calls << ids
      ids.to_h { |id| [id, { "id" => "Q98765", "title" => "Test franchise" }] }
    end

    Dir.mktmpdir do |directory|
      path = File.join(directory, "rate.lock")
      make_importer = -> { CatalogSagaFranchiseImport.new(@source, provider: fake, clock: -> { now }, lock_path: path) }
      assert_raises(ArgumentError) { make_importer.call.call(limit: 21) }
      assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) do
        result = make_importer.call.call(limit: 2)
        assert_equal({ queried: 2, confirmed: 2, next_cursor: "movie:#{second.id}" }, result)
        assert_equal original, first.reload.catalog_metadata_snapshot.source("wikidata")
        assert_equal [[first.imdb_id, second.imdb_id]], calls
        saga = CatalogSaga.in_source_key(@source.key).sole
        assert_equal "disabled", saga.generation_state
        assert_raises(ArgumentError) { make_importer.call.call(limit: 2, after: result.fetch(:next_cursor)) }
        assert_equal 1, calls.size
        now += 61.seconds
        assert_equal({ queried: 1, confirmed: 1, next_cursor: nil },
          make_importer.call.call(limit: 2, after: result.fetch(:next_cursor)))
        assert_equal [third.imdb_id], calls.last
        assert_equal 3, saga.reload.members.count
        assert_equal saga.id, CatalogSaga.in_source_key(@source.key).sole.id
        assert_equal 0, make_importer.call.call(limit: 20).fetch(:queried)
      end
    end
  end

  test "incomplete initial response does not persist evidence and a failed attempt is rate limited" do
    first = movie("Uno", "tt1234501")
    second = movie("Dos", "tt1234502")
    fake = Object.new
    fake.define_singleton_method(:franchises) { |ids| { ids.first => nil } }
    Dir.mktmpdir do |directory|
      path = File.join(directory, "rate.lock")
      importer = CatalogSagaFranchiseImport.new(@source, provider: fake, lock_path: path)
      assert_raises(CatalogMetadataClient::Unavailable) { importer.call(limit: 2) }
      assert_empty first.reload.catalog_metadata_snapshot.source("wikidata_franchise")
      assert_empty second.reload.catalog_metadata_snapshot.source("wikidata_franchise")
      assert_empty CatalogSaga.in_source_key(@source.key)
      assert_raises(ArgumentError) { importer.call(limit: 2) }
    end
  end

  test "targeted Wikidata query contains only public IDs and rejects ambiguous entity membership" do
    rows = [
      ["tt1234501", "Q123", "Q98765"], ["tt1234502", "Q124", "Q98765"], ["tt1234502", "Q125", "Q98765"]
    ].map do |id, entity, group|
      { "imdb" => id, "film" => "https://www.wikidata.org/entity/#{entity}", "field" => "franchise",
        "value" => "https://www.wikidata.org/entity/#{group}", "valueLabel" => "Franchise" }
        .transform_values { |value| { "value" => value } }
    end
    queries = []
    fake = Object.new
    fake.define_singleton_method(:get) do |url, **params|
      queries << [url, params.fetch(:query)]
      { "results" => { "bindings" => rows } }
    end
    result = MovieCatalogMetadata.new(fake).franchises(%w[tt1234501 tt1234502 tt1234503])
    assert_equal({ "id" => "Q98765", "title" => "Franchise" }, result.fetch("tt1234501"))
    assert_nil result.fetch("tt1234502")
    assert_nil result.fetch("tt1234503")
    assert_equal 1, queries.size
    assert_equal MovieCatalogMetadata::WIKIDATA, queries.first.first
    assert_includes queries.first.last, 'VALUES ?imdb { "tt1234501" "tt1234502" "tt1234503" }'
    refute_match(/localId|P161|P57|P921/, queries.first.last)
    assert_raises(ArgumentError) { MovieCatalogMetadata.new(fake).franchises(["not an IMDb ID"]) }
  end

  test "empty normal data cannot erase positive franchise evidence for the same identity" do
    first = movie("Uno", "tt1234501")
    second = movie("Dos", "tt1234502")
    [first, second].each { |film| franchise(film) }
    detection = CatalogSagaRelationshipDiscovery.new(@source.key)
    detection.incorporate([first, second])
    saga = CatalogSaga.in_source_key(@source.key).sole
    CatalogSagaRelationship.retain_provider_evidence(first, {})
    first.record_catalog_metadata("wikidata", {})
    detection.incorporate([first.reload])
    assert_equal 2, saga.reload.members.count
    assert_equal "Q98765", first.catalog_metadata_snapshot.source("wikidata_franchise").dig("franchise", "id")
  end

  test "a newly named physical folder does not duplicate a persisted metadata group" do
    first = movie("Uno", "tt1234501")
    second = movie("Dos", "tt1234502")
    [first, second].each { |film| franchise(film) }
    CatalogSagaRelationshipDiscovery.new(@source.key).incorporate([first, second])
    saga = CatalogSaga.in_source_key(@source.key).sole
    first.update!(relative_path: "Movies/Sagas/Franchise/One.mp4")
    second.update!(relative_path: "Movies/Sagas/Franchise/Two.mp4")
    CatalogSagaDiscovery.new(@source.key).incorporate([first.relative_path, second.relative_path])
    assert_equal saga.id, CatalogSaga.in_source_key(@source.key).sole.id
    assert_equal 2, saga.members.count
  end

  test "two encodes of an unidentified NFO title are not two works" do
    Dir.mktmpdir do |directory|
      source = MediaSource.new(location: directory)
      [["Encode A", "<year>2003</year>"], ["Encode B", ""]].each do |folder, year|
        root = Pathname(directory).join("Movies", folder)
        root.mkpath
        root.join("movie.mp4").write("synthetic")
        root.join("movie.nfo").write("<movie><title>Local title</title><originaltitle>Original title</originaltitle>#{year}<set><name>Explicit Collection</name></set></movie>")
      end
      LibraryScan.new(source).call
      assert_equal 2, MediaItem.in_source(source).where(kind: "movie").count
      assert_empty CatalogSaga.in_source_key(source.key)
    end
  end

  test "a grouping write failure rolls back the entire successful enrichment response, not the rate limit" do
    first = movie("Uno", "tt1234501")
    second = movie("Dos", "tt1234502")
    first.record_catalog_metadata("wikidata", { "imdb_id" => first.imdb_id, "genres" => ["Drama"] })
    before = first.reload.catalog_metadata_snapshot.source("wikidata")
    fake = Object.new
    calls = []
    fake.define_singleton_method(:franchises) do |ids|
      calls << ids
      ids.to_h { |id| [id, { "id" => "Q98765", "title" => "Test franchise" }] }
    end
    conn = ActiveRecord::Base.connection
    conn.execute(<<~SQL)
      CREATE TEMP TRIGGER reject_franchise_member BEFORE INSERT ON catalog_saga_members
      WHEN NEW.media_item_id = #{second.id}
      BEGIN SELECT RAISE(ABORT, 'synthetic grouping write failure'); END;
    SQL
    Dir.mktmpdir do |directory|
      path = File.join(directory, "rate.lock")
      importer = CatalogSagaFranchiseImport.new(@source, provider: fake, lock_path: path)
      assert_raises(ActiveRecord::StatementInvalid) { importer.call(limit: 2) }
      assert_equal before, first.reload.catalog_metadata_snapshot.source("wikidata")
      assert_empty first.catalog_metadata_snapshot.source("wikidata_franchise")
      assert_empty second.reload.catalog_metadata_snapshot.source("wikidata_franchise")
      assert_empty CatalogSaga.in_source_key(@source.key)
      assert_equal 0, CatalogSagaMember.joins(:catalog_saga).where(catalog_sagas: { source_key: @source.key }).count
      assert_raises(ArgumentError) { importer.call(limit: 2) }
      assert_equal 1, calls.size
    end
  ensure
    conn&.execute("DROP TRIGGER IF EXISTS reject_franchise_member")
  end

  private

  def movie(title, imdb_id, source: @source)
    MediaItem.create!(source_key: source.key, kind: "movie", relative_path: "Movies/#{title}.mp4",
      category: "Movies", title: title, search_text: title, imdb_id: imdb_id, scan_token: "fixture",
      byte_size: 100, file_modified_at: Time.current)
  end

  def franchise(entry, id: "Q98765", title: "Test franchise", imdb_id: entry.imdb_id)
    entry.record_catalog_metadata("wikidata", { "imdb_id" => imdb_id,
      "franchise" => { "id" => id, "title" => title } })
  end
end
