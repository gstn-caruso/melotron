require "test_helper"
require "tmpdir"
require "base64"

class CatalogPeopleTest < ActionDispatch::IntegrationTest
  setup do
    @previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("catalog-people")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    @source = MediaSource.new
    @film = film("Faro")
    @series = MediaCollection.create!(source_key: @source.key, kind: "series", category: "Series",
      relative_path: "Series/Horizonte", title: "Horizonte", search_text: "horizonte", scan_token: "test")
    @other = film("Homónimo")
    @names_only = film("Nombre sin ID")
    @outside = film("Ajeno", source_key: "other-library")
    @unavailable = film("Retirado", available: false)
    @stale = film("Viejo")
    register(@film, "director", "Q100", "Ana López")
    register(@series, "cast", "Q100", "Ana Lopez", "Capitana")
    register(@other, "director", "Q200", "Ana López")
    register(@outside, "director", "Q100", "Ana López")
    register(@unavailable, "director", "Q100", "Ana López")
    register(@stale, "director", "Q100", "Ana López")
    @stale.update!(title: "Nuevo título")
    @names_only.record_catalog_metadata("cinemeta", { "credits" => { "director" => [{ "name" => "Ana López" }] } })
    @profile = Profile.create!(name: "Person profile")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  teardown do
    FileUtils.rm_rf(@root)
    ENV["MELOTRON_MEDIA_SOURCE"] = @previous_source
  end

  test "verified credits navigate to local film and series role grids but do not join homonyms by name" do
    get media_item_path(@film)
    assert_select ".catalog-credits a[href=?]", catalog_person_path(provider: "wikidata", id: "Q100"), text: "Ana López"
    get media_collection_path(@series)
    assert_select ".catalog-credits a[href=?]", catalog_person_path(provider: "wikidata", id: "Q100"), text: "Ana Lopez (Capitana)"
    FileUtils.rm_rf(@root)
    get catalog_person_path(provider: "wikidata", id: "Q100")
    assert_response :success
    assert_select "h1", text: /Ana L[oó]pez/
    assert_select "#person-director-title"
    assert_select "#person-cast-title"
    assert_select ".media-card[href=?]", media_item_path(@film), count: 1
    assert_select ".media-card[href=?]", media_collection_path(@series), count: 1
    assert_equal 2, css_select(".media-card").size
    get catalog_person_path(provider: "wikidata", id: "Q200")
    assert_select ".media-card[href=?]", media_item_path(@other), count: 1
    assert_equal 1, css_select(".media-card").size
    get media_item_path(@names_only)
    assert_select ".catalog-credits dd", text: "Ana López"
    assert_select ".catalog-credits dd a", count: 0
    get catalog_person_path(provider: "wikidata", id: "Q9999")
    assert_response :not_found
    get catalog_person_path(provider: "wikidata", id: "not-an-id")
    assert_response :not_found
  end

  test "identified homonyms within one title stay separate and name-only credit is not assigned an ID" do
    @film.record_catalog_metadata("wikidata", { "credits" => { "director" => [
      credit("Q100", "Ana López"), credit("Q200", "Ana López"), { "name" => "Ana López" }] } })
    get media_item_path(@film)
    assert_select ".catalog-credits dd a[href=?]", catalog_person_path(provider: "wikidata", id: "Q100"), count: 1
    assert_select ".catalog-credits dd a[href=?]", catalog_person_path(provider: "wikidata", id: "Q200"), count: 1
    assert_equal 3, @film.reload.catalog_details.dig(:credits, "director").size
  end

  test "normal bounded series enrichment preserves verified identities and caches both providers" do
    @series.update!(imdb_id: "tt1234567")
    provider = Object.new
    requests = []
    provider.define_singleton_method(:cinemeta_series) do |id|
      requests << [:cinemeta, id]
      { "imdb_id" => id, "credits" => { "cast" => [{ "name" => "Cinemeta name" }] } }
    end
    provider.define_singleton_method(:wikidata) do |batch|
      requests << [:wikidata, batch.map(&:id)]
      batch.to_h do |show|
        [show.id, { "imdb_id" => "tt1234567", "credits" => { "cast" => [
          { "name" => "Verified actress", "person" => { "provider" => "wikidata", "id" => "Q4500" } }] } }]
      end
    end
    importer = CatalogMetadataImport.new(@source, movies: provider)
    assert_equal 1, importer.refresh("series", limit: 1).fetch(:updated)
    assert_equal 0, importer.refresh("series", limit: 1).fetch(:updated)
    assert_equal [[:cinemeta, "tt1234567"], [:wikidata, [@series.id]]], requests
    assert_equal "Q4500", @series.reload.catalog_details.dig(:credits, "cast").find { |person| person["person"] }.dig("person", "id")
  end

  test "rejecting a work identity removes its provider person link from the work and person page" do
    @film.record_catalog_metadata("wikidata", {
      "imdb_id" => "tt1234567", "credits" => { "director" => [credit("Q100", "Ana López")] }
    }, input_id: "tt1234567")
    @film.imdb_match_decisions.create!(imdb_id: "tt1234567", status: "rejected", media_identity: @film.imdb_match_identity)
    get media_item_path(@film)
    assert_select ".catalog-credits a[href=?]", catalog_person_path(provider: "wikidata", id: "Q100"), count: 0
    get catalog_person_path(provider: "wikidata", id: "Q100")
    assert_select ".media-card[href=?]", media_item_path(@film), count: 0
    assert_select ".media-card[href=?]", media_collection_path(@series), count: 1
  end

  test "manual credit correction removes the verified link, restoring the original revives it and display ordering" do
    @film.store_manual_metadata!("credits" => { "director" => [{ "name" => "Ana López" }] })
    get media_item_path(@film)
    assert_select ".catalog-credits dd", text: "Ana López"
    assert_select ".catalog-credits a[href=?]", catalog_person_path(provider: "wikidata", id: "Q100"), count: 0
    get catalog_person_path(provider: "wikidata", id: "Q100")
    assert_select ".media-card[href=?]", media_item_path(@film), count: 0
    assert_select ".media-card[href=?]", media_collection_path(@series), count: 1

    another = film("Original title", year: 2020)
    register(another, "director", "Q100", "Ana López")
    another.store_manual_metadata!("title" => "Edited later work", "year" => 1990)
    @film.store_manual_metadata!("title" => "Edited Faro", "year" => 2025)
    get media_item_path(@film)
    assert_select ".catalog-credits a[href=?]", catalog_person_path(provider: "wikidata", id: "Q100"), count: 1
    get catalog_person_path(provider: "wikidata", id: "Q100")
    assert_equal ["Edited Faro", "Edited later work"], css_select("section[aria-labelledby=person-director-title] .card-title").map(&:text)
  end

  test "person work candidates preload provider decisions by batches and omit manually replaced credits" do
    MediaItem.insert_all!(205.times.map do |index|
      title = "Film #{index}"
      person = credit("Q777", "Test person")
      { source_key: @source.key, title: title, kind: "movie", category: "Películas",
        search_text: title.downcase, relative_path: "Películas/#{title}.mp4", byte_size: 1,
        file_modified_at: Time.current, scan_token: "test",
        catalog_metadata: { identity: ["movie", title, nil, nil, nil, nil], sources: {
          wikidata: { imdb_id: "tt1234567", credits: { director: [person] } }
        } },
        manual_metadata: index < 105 ? { credits: { director: [{ name: "Different" }] } } : {} }
    end)
    queries = []
    listener = ->(*args) { payload = args.last; queries << payload[:sql] unless payload[:cached] || payload[:name] == "SCHEMA" }
    result = ActiveSupport::Notifications.subscribed(listener, "sql.active_record") do
      CatalogPeople.new(items: MediaItem.in_source(@source), collections: MediaCollection.in_source(@source))
        .find(ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q777"))
    end
    assert_equal 100, result.works.fetch("director").size
    assert_equal 4, queries.count { |sql| sql.include?("json_tree") }
    assert_operator queries.size, :<, 18, queries.inspect
  end

  test "home presents top three direction counts and every third-place tie without gender quotas" do
    8.times do |index|
      gender = case index
      when 6 then %w[Q6581072 Q1052281]
      when 7 then []
      else [index.even? ? "Q6581072" : "Q6581097"]
      end
      (index == 4 ? 6 : index + 1).times do |number|
        entry = film("Feature #{index}-#{number}")
        entry.record_catalog_metadata("wikidata", {
          "credits" => { "director" => [credit("Q#{1000 + index}", "Director #{index}").merge("gender_claims" => gender)] }
        })
      end
    end
    register(@film, "director", "Q1234", "Name alone")
    @other.record_catalog_metadata("wikidata", { "credits" => { "director" => [
      credit("Q1235", "Conflicting").merge("gender_claims" => %w[Q6581072 Q6581097]) ] } })
    register(@series, "cast", "Q1007", "Director 7")
    get catalog_home_path
    assert_response :success
    expected = %w[Q1007 Q1006 Q1004 Q1005]
    assert_equal expected.map { |qid| catalog_person_path(provider: "wikidata", id: qid, rol: "director") },
      css_select("#home-directors a").map { |link| link["href"] }
    get catalog_person_path(provider: "wikidata", id: "Q1007", rol: "director")
    assert_response :success
    assert_select "#person-director-title"
    assert_select "#person-cast-title", count: 0
    assert_select ".media-card", count: 8
    get catalog_person_path(provider: "wikidata", id: "Q1007")
    assert_select "#person-cast-title"
  end

  test "Actuación ranks exact people across root movies and series, retains co-stars and follows role links" do
    cast = ->(id, name) { credit(id, name) }
    lead = cast.call("Q9001", "A Lead")
    second = cast.call("Q9002", "B Lead")
    tied = [cast.call("Q9003", "C Actor"), cast.call("Q9004", "D Actor")]
    below = (6..11).map { |index| cast.call("Q900#{index}", "Z Below #{index}") }
    @film.record_catalog_metadata("wikidata", { "credits" => { "cast" => [lead, second, *tied, lead, *below] } })
    @other.record_catalog_metadata("wikidata", { "credits" => { "cast" => [lead, second, *tied] } })
    film("Third casting").record_catalog_metadata("wikidata", { "credits" => { "cast" => [lead, second] } })
    @series.record_catalog_metadata("wikidata", { "credits" => { "cast" => [lead], "director" => [cast.call("Q9005", "Series director")] } })
    [@outside, @unavailable, @stale].each_with_index do |entry, index|
      entry.record_catalog_metadata("wikidata", { "credits" => { "cast" => [below[index]] } })
    end
    @stale.update!(title: "Stale casting identity")
    episode = MediaItem.create!(source_key: @source.key, kind: "episode", category: "Series", title: "Episode fixture", relative_path: "Series/Horizonte/S01E01.mp4", search_text: "episode", byte_size: 1, file_modified_at: Time.current, scan_token: "test")
    episode.record_catalog_metadata("wikidata", { "credits" => { "cast" => [below[3]] } })
    @names_only.record_catalog_metadata("wikidata", { "credits" => { "cast" => [below[4]] } })
    @names_only.store_manual_metadata!("credits" => { "cast" => [{ "name" => "No verified identity" }] })
    people = CatalogPeople.new(items: MediaItem.in_source(@source), collections: CatalogGroup.in_source(@source)).featured_cast
    assert_equal({ "Q9001" => 4, "Q9002" => 3, "Q9003" => 2, "Q9004" => 2 }, people.to_h { |person| [person.identity.id, person.count] })
    assert_includes people.first.work_refs, ["series", @series.id]
    refute people[1].work_refs.any? { |kind, _| kind == "series" }
    get catalog_home_path, headers: { "Accept-Language" => "es" }
    assert_response :success
    assert_select "#home-cast-title", text: "Actuación"
    assert_equal %w[Q9001 Q9002 Q9003 Q9004].map { |qid| catalog_person_path(provider: "wikidata", id: qid, rol: "cast") },
      css_select("#home-cast a.media-card").map { |link| link["href"] }
    assert_select "#home-directors a[href=?]", catalog_person_path(provider: "wikidata", id: "Q9005", rol: "director"), count: 0
    assert_select "#home-cast .card-meta", count: 0
    @series.store_manual_metadata!("credits" => { "cast" => [second] })
    get catalog_home_path
    assert_equal catalog_person_path(provider: "wikidata", id: "Q9002", rol: "cast"), css_select("#home-cast a.media-card").first["href"]
    @series.store_manual_metadata!("credits" => { "cast" => [lead] })
    ProfileMoviePreferences.new(@profile).update!(@other, "hide")
    get catalog_home_path
    below_link = catalog_person_path(provider: "wikidata", id: below.last.dig("person", "id"), rol: "cast")
    assert_select "#home-cast a[href=?]", below_link, count: 1
    ProfileMoviePreferences.new(@profile).update!(@other, "restore")
    get catalog_home_path
    assert_select "#home-cast a[href=?]", below_link, count: 0
    get catalog_person_path(provider: "wikidata", id: "Q9001", rol: "cast")
    assert_response :success
    assert_select "#person-cast-title"
    assert_select "#person-director-title", count: 0
    assert_select ".media-card", count: 4
    ProfileMoviePreferences.new(@profile).update!(@film, "hide")
    get catalog_person_path(provider: "wikidata", id: "Q9001", rol: "cast")
    assert_select ".media-card", count: 3
    assert_select ".media-card[href=?]", media_item_path(@film), count: 0
    ProfileMoviePreferences.new(@profile).update!(@film, "restore")
    get catalog_person_path(provider: "wikidata", id: "Q9001", rol: "cast")
    assert_select ".media-card", count: 4
  end

  test "a movie and a root series with the same numeric ID count as different works" do
    person = credit("Q987654380", "Actor fixture")
    movie = film("Same numeric ID", id: 987654380)
    series = MediaCollection.create!(id: movie.id, source_key: @source.key, kind: "series", category: "Series",
      relative_path: "Series/Same ID", title: "Same ID", search_text: "same id", scan_token: "test")
    [movie, series].each { |entry| entry.record_catalog_metadata("wikidata", { "credits" => { "cast" => [person] } }) }
    people = CatalogPeople.new(items: MediaItem.in_source(@source), collections: CatalogGroup.in_source(@source)).featured_cast
    assert_equal "Q987654380", people.first.identity.id
    assert_equal 2, people.first.count
    assert_equal Set[["movie", movie.id], ["series", movie.id]], people.first.work_refs
  end

  test "home excludes hidden films, stale evidence, name-only and unrelated role, keeping distinct homonyms" do
    original = ENV["MELOTRON_HOME_THEMES_ENABLED"]
    ENV["MELOTRON_HOME_THEMES_ENABLED"] = "1"
    male = credit("Q3000", "Shared name").merge("gender_claims" => ["Q6581097"])
    female = credit("Q3001", "Shared name").merge("gender_claims" => ["Q6581072"])
    @film.record_catalog_metadata("wikidata", { "credits" => { "director" => [male] } })
    @other.record_catalog_metadata("wikidata", { "credits" => { "director" => [female] } })
    [@outside, @unavailable, @stale].each do |entry|
      entry.record_catalog_metadata("wikidata", { "credits" => { "director" => [male] } })
    end
    @stale.update!(title: "Changed identity")
    @series.record_catalog_metadata("wikidata", { "credits" => { "cast" => [male] } })
    @names_only.record_catalog_metadata("wikidata", { "credits" => { "director" => [
      { "name" => "No identity", "gender_claims" => ["Q6581072"] }] } })
    disputed = film("Conflict")
    disputed.record_catalog_metadata("wikidata", { "credits" => { "director" => [
      credit("Q4000", "Conflict").merge("gender_claims" => %w[Q6581097 Q6581072]) ] } })
    get catalog_home_path
    assert_select "#home-directors a", count: 3
    assert_select "#home-directors a[href=?] .card-title", catalog_person_path(provider: "wikidata", id: "Q3000", rol: "director"), count: 1
    assert_select "#home-directors .card-meta", count: 0
    assert_select "#home-directors a[href=?]", catalog_person_path(provider: "wikidata", id: "Q3001", rol: "director"), count: 1
    ProfileMoviePreferences.new(@profile).update!(@film, "hide")
    get catalog_home_path
    assert_select "#home-directors a", count: 2
    assert_select "#home-directors a[href=?]", catalog_person_path(provider: "wikidata", id: "Q3001", rol: "director"), count: 1
    @other.store_manual_metadata!("credits" => { "director" => [{ "name" => "Corrected name" }] })
    get catalog_home_path
    assert_select "#home-directors a", count: 1
    assert_select "#home-directors a[href=?]", catalog_person_path(provider: "wikidata", id: "Q4000", rol: "director"), count: 1
  ensure
    ENV["MELOTRON_HOME_THEMES_ENABLED"] = original
  end

  test "first verified daily Wikidata refresh updates legacy P21 claims and subsequent refresh removes them" do
    @film.create_imdb_title_match!(imdb_id: "tt1234567", media_identity: @film.imdb_match_identity)
    @film.reload
    url = "https://www.wikidata.org/wiki/Q123"
    prior = credit("Q100", "Ana López")
    assert CatalogEnrichmentProgress.new(@film).record("wikidata", {
      "url" => url, "imdb_id" => "tt1234567", "credits" => { "director" => [prior] }
    }, outcome: "found", at: 91.days.ago)
    assert_nil @film.reload.catalog_metadata_snapshot.input_id("wikidata")
    get catalog_home_path
    assert_select "#home-directors a[href=?]", catalog_person_path(provider: "wikidata", id: "Q100", rol: "director"), count: 1
    budget = Object.new
    def budget.available?(_) = true
    def budget.counts = {}
    def budget.cooldowns = {}
    movies = Object.new
    incoming = credit("Q100", "New spelling").merge("gender_claims" => ["Q6581072"])
    movies.define_singleton_method(:wikidata) do |entries|
      entries.to_h { |entry| [entry.id, { "url" => url, "input_id" => "tt1234567", "imdb_id" => "tt1234567", "credits" => { "director" => [incoming] } }] }
    end
    wiki = Object.new
    def wiki.verified_synopses(_) = {}
    sources = Object.new
    def sources.verified_sources(entries) = entries.to_h { |entry| [entry.id, []] }
    run = -> { DailyCatalogEnrichment.new(@source, budget: budget, movies: movies, wiki: wiki, film_sources: sources).call(limit: 1) }
    assert_equal 1, run.call.fetch(:updated)
    get catalog_home_path
    assert_select "#home-directors a[href=?]", catalog_person_path(provider: "wikidata", id: "Q100", rol: "director"), text: /Ana López/
    assert_equal ["Q6581072"], @film.reload.imported_metadata.dig("wikidata", "credits", "director", 0, "gender_claims")
    travel 91.days do
      incoming.delete("gender_claims")
      assert_equal 1, run.call.fetch(:updated)
      get catalog_home_path
      assert_select "#home-directors a[href=?]", catalog_person_path(provider: "wikidata", id: "Q100", rol: "director"), count: 1
      assert_equal [prior], @film.reload.imported_metadata.dig("wikidata", "credits", "director")
    end
  ensure
    FileUtils.rm_f(Rails.root.join("storage", "catalog-enrichment-#{@source.key}.json"))
  end

  test "same Wikidata URL does not carry previous director credits across a corrected nonnil work identity" do
    @film.create_imdb_title_match!(imdb_id: "tt1234567", media_identity: @film.imdb_match_identity)
    @film.reload
    url = "https://www.wikidata.org/wiki/Q123"
    old_credit = credit("Q100", "Old credit").merge("gender_claims" => ["Q6581072"])
    assert @film.record_catalog_metadata("wikidata", { "url" => url, "imdb_id" => "tt1234567", "credits" => { "director" => [old_credit] } }, input_id: "tt1234567")
    @film.imdb_title_match.update!(imdb_id: "tt7654321")
    @film.reload
    current = credit("Q100", "Current credit")
    assert CatalogEnrichmentProgress.new(@film).record("wikidata", { "url" => url, "imdb_id" => "tt7654321", "credits" => { "director" => [current] } }, outcome: "found", input_id: "tt7654321")
    assert_equal [current], @film.reload.imported_metadata.dig("wikidata", "credits", "director")
    get catalog_home_path
    assert_select "#home-directors a[href=?]", catalog_person_path(provider: "wikidata", id: "Q100", rol: "director"), count: 1
  end

  test "director ranking materializes only credited movies and counts matching works without P21" do
    MediaItem.insert_all!(205.times.map do |index|
      title = "Uncredited #{index}"
      { source_key: @source.key, title: title, kind: "movie", category: "Películas",
        search_text: title.downcase, relative_path: "Películas/#{title}.mp4", byte_size: 1,
        file_modified_at: Time.current, scan_token: "test",
        catalog_metadata: { identity: ["movie", title, nil, nil, nil, nil], sources: {
          wikidata: { credits: { cast: [credit("Q700", "Director")] } }
        } } }
    end)
    director = credit("Q700", "Director")
    @film.record_catalog_metadata("wikidata", { "credits" => { "director" => [director.merge("gender_claims" => ["Q6581072"])] } })
    @other.record_catalog_metadata("wikidata", { "credits" => { "director" => [director] } })
    loaded = 0
    queries = []
    records = ->(*args) { payload = args.last; loaded += payload[:record_count] if payload[:class_name] == "MediaItem" }
    sql = ->(*args) { payload = args.last; queries << payload[:sql] unless payload[:cached] || payload[:name] == "SCHEMA" }
    result = ActiveSupport::Notifications.subscribed(records, "instantiation.active_record") do
      ActiveSupport::Notifications.subscribed(sql, "sql.active_record") do
        CatalogPeople.new(items: MediaItem.in_source(@source), collections: MediaCollection.in_source(@source)).featured_directors
      end
    end
    assert_equal 2, result.sole.count
    assert_operator loaded, :<, 10
    assert_operator queries.size, :<, 12, queries.inspect
  end

  test "Inicio and person page use attributed local portrait, optional public facts and no provider image URL" do
    isolate_featured_people
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654321")
    profile = CatalogPersonProfile.new(identity)
    @film.record_catalog_metadata("wikidata", { "credits" => { "director" => [credit(identity.id, "Portrait Director").merge("gender_claims" => ["Q6581072"])] } })
    get catalog_home_path, headers: { "Accept-Language" => "es" }
    assert_select "#home-directors .director-card .card-image img", count: 0
    image = Base64.decode64("UklGRkQAAABXRUJQVlA4IDgAAADQAgCdASoQABgAPm0skUWkIqGYBABABsSgB2AAEDYAAP75Hdv//kB//kB//kB//ID//iF3sgMAAA==").b
    assert profile.store({ "descriptions" => { "es" => "Directora de prueba" }, "citizenships" => { "es" => [{ "name" => "País", "qid" => "Q3" }] },
      "portrait" => { "author" => "Autor de prueba", "license" => "CC BY-SA 4.0", "file" => "Example.png" } }, image: image)
    path = catalog_person_portrait_path(provider: "wikidata", id: identity.id)
    get catalog_home_path, headers: { "Accept-Language" => "es" }
    assert_select "#home-directors .director-card .media-poster .card-image img[src=?]", path
    assert_select "#home-directors .media-poster .card-heading .card-title", count: 1
    assert_select "#home-directors .person-description", count: 0
    assert_select "#home-directors .person-citizenships, #home-directors .card-meta", count: 0
    assert_select "#home-directors-title", text: "Dirección"
    assert_select "#home-directors .portrait-credit", count: 0
    assert_select "#home-directors a.media-card[title=\"Ver ficha y créditos\"]", count: 1
    assert_select "#home-directors a", text: "Wikidata", count: 0
    assert_select "footer.catalog-footer .catalog-footer-wikidata a", count: 1
    get catalog_person_path(provider: "wikidata", id: identity.id), headers: { "Accept-Language" => "es" }
    assert_select ".person-overview .detail-cover img[src=?]", path
    assert_select ".person-description", text: "Directora de prueba"
    assert_select ".person-citizenships", text: /País/
    assert_select ".detail-overview a", text: "Wikidata", count: 0
    assert_select "footer.catalog-footer .catalog-footer-wikidata a", count: 1
    assert_select ".portrait-credit", text: /Autor de prueba.*CC BY-SA 4.0.*Wikimedia Commons/
    get path
    assert_response :success
    assert_equal "image/webp", response.media_type
    assert_equal image, response.body
    image_path = Rails.root.join("storage", "person-profiles", identity.id, "#{profile.portrait.fetch('digest')}.webp")
    Tempfile.create("private-fixture") do |file|
      file.binmode
      file.write(image)
      file.flush
      image_path.unlink
      File.symlink(file.path, image_path)
      get path
      assert_response :not_found
      get catalog_home_path
      assert_select "#home-directors .director-card .card-image img", count: 0
      image_path.unlink
      image_path.binwrite(image)
    end
    manifest_path = image_path.dirname.join("profile.json")
    original = manifest_path.read
    manifest_path.write(JSON.parse(original).merge("citizenships" => { "es" => [false] }).to_json)
    get catalog_person_path(provider: "wikidata", id: identity.id)
    assert_response :success
    assert_select ".person-citizenships", count: 0
    manifest_path.write(original)
    ProfileMoviePreferences.new(@profile).update!(@film, "hide")
    get path
    assert_response :not_found
  ensure
    FileUtils.rm_rf(Rails.root.join("storage", "person-profiles", identity.id)) if identity
  end

  test "director without portrait displays the best known verified visible work poster and serves its bytes" do
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654323")
    person = credit(identity.id, "Fixture Director").merge("gender_claims" => ["Q6581072"])
    popular = @film
    lower = film("Lower rated popularity")
    no_poster = film("No poster")
    hidden = film("Hidden")
    unrelated = @other
    stale = @stale
    [[popular, 100, 7.0], [lower, 70, 9.0], [no_poster, 500, 9.0],
      [hidden, 1000, 9.0], [unrelated, 900, 9.0], [stale, 800, 9.0]].each_with_index do |(entry, votes, rating), index|
      entry.record_catalog_metadata("wikidata", { "credits" => { "director" => [
        entry == unrelated ? credit("Q987654324", "Fixture Director") : person] } })
      imdb = "tt#{1234567 + index}"
      entry.create_imdb_title_match!(imdb_id: imdb, media_identity: entry.imdb_match_identity, rating: rating)
      entry.reload.record_catalog_metadata("imdb", { "match_identity" => entry.imdb_match_identity, "num_votes" => votes }, input_id: imdb)
    end
    stale.update!(title: "Retitled")
    ProfileMoviePreferences.new(@profile).update!(hidden, "hide")
    bytes = Base64.decode64("UklGRkQAAABXRUJQVlA4IDgAAADQAgCdASoQABgAPm0skUWkIqGYBABABsSgB2AAEDYAAP75Hdv//kB//kB//kB//ID//iF3sgMAAA==").b
    paths = [popular, lower, hidden, unrelated, stale].map do |entry|
      path = "#{CommercialPosters.destination(entry)}.webp"
      FileUtils.mkdir_p(File.dirname(path))
      File.binwrite(path, bytes)
      path
    end
    link = catalog_person_path(provider: identity.provider, id: identity.id, rol: "director")
    get catalog_home_path, headers: { "Accept-Language" => "es" }
    assert_response :success
    assert_select "#home-directors a[href=?] img[src=?][alt=?]", link, media_art_path(popular, cover_only: 1), "Afiche de Faro"
    assert_select "#home-directors a[href=?] .card-title", link, text: "Fixture Director"
    assert_select "#home-directors a[href=?] .card-meta", link, count: 0
    get media_art_path(popular, cover_only: 1)
    assert_response :success
    assert_equal bytes, response.body.b

    profile = CatalogPersonProfile.new(identity)
    assert profile.store({ "portrait" => { "author" => "Fixture", "license" => "CC BY-SA 4.0", "file" => "Example.png" } }, image: bytes)
    get catalog_home_path
    assert_select "#home-directors a[href=?] img[src=?]", link, catalog_person_portrait_path(provider: identity.provider, id: identity.id)
    assert_select "#home-directors a[href=?] img[src=?]", link, media_art_path(popular, cover_only: 1), count: 0
  ensure
    Array(paths).each { |path| FileUtils.rm_f(path) }
    FileUtils.rm_rf(Rails.root.join("storage", "person-profiles", identity.id)) if identity
  end

  test "Actuación uses a root series poster when no real portrait exists, never a cached frame" do
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654357")
    other = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654358")
    @series.record_catalog_metadata("wikidata", { "credits" => { "cast" => [credit(identity.id, "Actor fixture"), credit(other.id, "Co-star fixture")] } })
    @series.update!(artwork_path: "Series.png")
    bytes = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2ioAAAAASUVORK5CYII=").b
    File.binwrite(File.join(@root, "Series.png"), bytes)
    url = collection_art_path(@series, cover_only: 1)
    link = catalog_person_path(provider: "wikidata", id: identity.id, rol: "cast")
    other_link = catalog_person_path(provider: "wikidata", id: other.id, rol: "cast")
    get catalog_home_path, headers: { "Accept-Language" => "es" }
    assert_response :success
    assert_select "#home-cast a[href=?] img[src=?][alt=?]", link, url, "Afiche de Horizonte"
    assert_select "#home-cast a[href=?] img[src=?][alt=?]", other_link, url, "Afiche de Horizonte"
    assert_select "#home-cast a[href=?] .card-title", link, text: "Actor fixture"
    get url
    assert_response :success
    assert_equal bytes, response.body.b
    File.unlink(File.join(@root, "Series.png"))
    @series.update!(artwork_path: nil)
    episode = MediaItem.create!(source_key: @source.key, media_collection: @series, kind: "episode", category: "Series", title: "Episode fixture", relative_path: "Series/Horizonte/S01E01.mp4", search_text: "fixture", byte_size: 1, file_modified_at: Time.current, scan_token: "test")
    frame = Base64.decode64("UklGRkQAAABXRUJQVlA4IDgAAADQAgCdASoQABgAPm0skUWkIqGYBABABsSgB2AAEDYAAP75Hdv//kB//kB//kB//ID//iF3sgMAAA==").b
    frame_path = MediaFiles.new(episode, @source).send(:artifact_path, "art.webp")
    FileUtils.mkdir_p(frame_path.dirname)
    File.binwrite(frame_path, frame)
    get collection_art_path(@series, poster: 1, cache: 1)
    assert_response :success
    assert_equal frame, response.body.b
    get url
    assert_response :not_found
    get catalog_home_path
    assert_select "#home-cast a[href=?] img", link, count: 0
    assert_select "#home-cast a[href=?] .card-fallback", link, count: 1
    image = Base64.decode64("UklGRkQAAABXRUJQVlA4IDgAAADQAgCdASoQABgAPm0skUWkIqGYBABABsSgB2AAEDYAAP75Hdv//kB//kB//kB//ID//iF3sgMAAA==").b
    File.binwrite(File.join(@root, "Series.png"), bytes)
    @series.update!(artwork_path: "Series.png")
    assert CatalogPersonProfile.new(identity).store({ "portrait" => { "author" => "Fixture", "license" => "CC BY-SA 4.0", "file" => "Example.png" },
      "identity_facts" => { "citizenship_qids" => ["Q10"] }, "identity_facts_checked_at" => Time.current.to_i,
      "citizenship_flags" => [{ "qid" => "Q10", "code" => "JP", "names" => { "es" => "País A" }, "property" => "P297", "relation" => "P27" }] }, image: image)
    get catalog_home_path, headers: { "Accept-Language" => "es" }
    assert_select "#home-cast a[href=?] img[src=?]", link, catalog_person_portrait_path(provider: "wikidata", id: identity.id)
    assert_select "#home-cast a[href=?] .person-flag[title='País A'][aria-hidden=true]", link, text: "🇯🇵"
    assert_select "#home-cast a[href=?] img[src=?]", other_link, url
  ensure
    FileUtils.rm_f(frame_path) if frame_path
    FileUtils.rm_rf(Rails.root.join("storage", "person-profiles", identity.id)) if identity
  end

  test "featured cast poster lookup batches work queries for all tied people" do
    actors = 10.times.map { |index| credit("Q#{987654360 + index}", "Actor #{index}") }
    @series.record_catalog_metadata("wikidata", { "credits" => { "cast" => actors } })
    @series.update!(artwork_path: "Cast.png")
    bytes = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2ioAAAAASUVORK5CYII=").b
    File.binwrite(File.join(@root, "Cast.png"), bytes)
    items, collections = MediaItem.in_source(@source), CatalogGroup.in_source(@source)
    people = CatalogPeople.new(items: items, collections: collections).featured_cast
    assert_equal 10, people.size
    queries = []
    listener = ->(*args) { payload = args.last; queries << payload[:sql] unless payload[:cached] || payload[:name] == "SCHEMA" }
    cards = ActiveSupport::Notifications.subscribed(listener, "sql.active_record") do
      CatalogPersonCard.build(people, role: "cast", items: items, collections: collections, source: @source)
    end
    assert_equal [@series.id], cards.map { |card| card.poster.id }.uniq
    assert_operator queries.size, :<, 10, queries.inspect
  end

  test "missing or invalid poster evidence falls back deterministically to an existing directed sidecar" do
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654325")
    person = credit(identity.id, "Sidecar Director").merge("gender_claims" => ["Q6581072"])
    missing = @film
    first = film("A first", artwork_path: "A.png", imdb_id: "tt1234567", imdb_rating: 7.5)
    second = film("B second", artwork_path: "B.png", imdb_id: "tt1234568", imdb_rating: 7.5)
    missing.update!(artwork_path: "missing.png", imdb_id: "tt1234569", imdb_rating: 9)
    [first, second, missing].each { |entry| entry.record_catalog_metadata("wikidata", { "credits" => { "director" => [person] } }) }
    # A vote count associated with a different IMDb identity cannot outrank
    # another work. Equal actual ratings use title then local ID.
    second.record_catalog_metadata("imdb", { "match_identity" => second.imdb_match_identity, "num_votes" => 1000 }, input_id: "tt9999999")
    bytes = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aUO0AAAAASUVORK5CYII=").b
    %w[A.png B.png].each { |file| File.binwrite(File.join(@root, file), bytes) }
    link = catalog_person_path(provider: identity.provider, id: identity.id, rol: "director")
    get catalog_home_path
    assert_select "#home-directors a[href=?] img[src=?]", link, media_art_path(first, cover_only: 1)
    get media_art_path(first, cover_only: 1)
    assert_response :success
    assert_equal bytes, response.body.b
    File.unlink(File.join(@root, "A.png"))
    get catalog_home_path
    assert_select "#home-directors a[href=?] img[src=?]", link, media_art_path(second, cover_only: 1)
    File.unlink(File.join(@root, "B.png"))
    get catalog_home_path
    assert_select "#home-directors a[href=?] img", link, count: 0
    assert_select "#home-directors a[href=?] .card-fallback", link, count: 1
  end

  test "invalid artwork cannot win and a lost poster resource cannot deliver a cached video frame" do
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654326")
    person = credit(identity.id, "Poster Director").merge("gender_claims" => ["Q6581072"])
    invalid = @film
    invalid.update!(artwork_path: "invalid.png", imdb_rating: 9)
    valid = film("Valid cover", imdb_rating: 7)
    [invalid, valid].each { |entry| entry.record_catalog_metadata("wikidata", { "credits" => { "director" => [person] } }) }
    bytes = Base64.decode64("UklGRkQAAABXRUJQVlA4IDgAAADQAgCdASoQABgAPm0skUWkIqGYBABABsSgB2AAEDYAAP75Hdv//kB//kB//kB//ID//iF3sgMAAA==").b
    poster = "#{CommercialPosters.destination(valid)}.webp"
    FileUtils.mkdir_p(File.dirname(poster))
    File.binwrite(poster, bytes)
    frame = MediaFiles.new(valid, @source).send(:artifact_path, "backdrop.webp")
    FileUtils.mkdir_p(frame.dirname)
    frame.binwrite(bytes)
    link = catalog_person_path(provider: identity.provider, id: identity.id, rol: "director")
    ["not an image", ""].each do |bad|
      File.binwrite(File.join(@root, "invalid.png"), bad)
      get catalog_home_path, headers: { "Accept-Language" => "es" }
      assert_select "#home-directors a[href=?] img[alt=?]", link, "Afiche de Valid cover"
    end
    url = css_select("#home-directors a[href='#{link}'] img").sole["src"]
    get url
    assert_response :success
    assert_equal bytes, response.body.b
    File.unlink(poster)
    get url
    assert_response :not_found
    File.binwrite(poster, bytes)
    ProfileMoviePreferences.new(@profile).update!(valid, "hide")
    get url
    assert_response :not_found
  ensure
    FileUtils.rm_f(poster) if poster
    FileUtils.rm_f(frame) if frame
  end

  test "daily job imports due director profiles within its existing optional bounded provider run" do
    isolate_featured_people
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654322")
    @film.record_catalog_metadata("wikidata", { "credits" => { "director" => [credit(identity.id, "New director").merge("gender_claims" => ["Q6581072"])] } })
    calls = []
    budget = Object.new
    def budget.available?(_) = true
    def budget.counts = {}
    def budget.cooldowns = {}
    budget.define_singleton_method(:get) do |url, **params|
      calls << [url, params]
      { "entities" => { identity.id => { "id" => identity.id, "descriptions" => { "es" => { "value" => "Directora de cine" } }, "claims" => {} } } }
    end
    runner = ->(enabled) { DailyCatalogEnrichment.new(@source, budget: budget).call(person_profiles: enabled) }
    runner.call(false)
    assert_empty calls
    assert_equal 1, runner.call(true).fetch(:person_profiles)
    assert_equal 2, calls.size
    assert_equal identity.id, calls.first.last.fetch(:ids)
    assert_equal 0, runner.call(true).fetch(:person_profiles)
    assert_equal 2, calls.size
    get catalog_home_path, headers: { "Accept-Language" => "es" }
    assert_select "#home-directors .person-description", count: 0
    get catalog_person_path(provider: "wikidata", id: identity.id), headers: { "Accept-Language" => "es" }
    assert_select ".person-description", text: "Directora de cine"
    assert_select "#home-directors img", count: 0
  ensure
    FileUtils.rm_rf(Rails.root.join("storage", "person-profiles", identity.id)) if identity
    FileUtils.rm_f(Rails.root.join("storage", "catalog-enrichment-#{@source.key}.json"))
  end

  test "one explicit portrait repair reads P18 only, preserves fresh biography and checkpoint, no repeated call" do
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654323")
    @film.record_catalog_metadata("wikidata", { "credits" => { "director" => [credit(identity.id, "Repair director").merge("gender_claims" => ["Q6581072"])] } })
    profile = CatalogPersonProfile.new(identity)
    old_at = 2.hours.ago.change(usec: 0)
    facts = { "descriptions" => { "es" => "Biografía existente" }, "citizenships" => { "es" => [{ "name" => "País", "qid" => "Q3" }] } }
    assert profile.store(facts, at: old_at)
    calls = []
    client = Object.new
    filename = "Example.png"
    thumb = "https://thumb.wikimedia.org/wikipedia/commons/thumb/7/70/Example.png/500px-Example.png"
    client.define_singleton_method(:get) do |url, **params|
      calls << [url, params]
      if url.include?("www.wikidata.org")
        { "entities" => { identity.id => { "id" => identity.id, "claims" => { "P18" => [{ "rank" => "normal", "mainsnak" => { "snaktype" => "value", "datavalue" => { "value" => filename } } }] } } } }
      else
        { "query" => { "pages" => [{ "title" => "File:#{filename}", "ns" => 6, "imageinfo" => [{ "mime" => "image/png", "thumburl" => thumb,
          "extmetadata" => { "LicenseShortName" => { "value" => "Public domain" }, "Copyrighted" => { "value" => "False" }, "Artist" => { "value" => "Fixture author" } } }] }] } }
      end
    end
    Tempfile.create(["repair-synthetic", ".png"]) do |image|
      assert system("ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "color=blue:size=16x24", "-frames:v", "1", "-threads", "1", image.path, out: File::NULL, err: File::NULL)
      client.define_singleton_method(:get_image) { |url| calls << [url, :image]; File.binread(image.path) }
      checkpoint = Rails.root.join("storage", "catalog-enrichment-#{@source.key}.json")
      prior = { "next_slot" => 3, "identity_mode" => true, "musicbrainz" => 1.hour.from_now.to_i }
      checkpoint.write(prior.to_json)
      repair = -> { DailyCatalogEnrichment.new(@source, client: client).call(person_portrait_retry: [identity.id, "Q9999999"], requests: 6, seconds: 60) }
      result = repair.call
      assert_equal({ attempted: 1, recovered: 1, skipped: 1, stopped: false }, result.fetch(:portrait_retry))
      assert_equal({ "wikidata" => 3 }, result.fetch(:requests))
      assert_equal 0, result.fetch(:inspected)
      assert_equal "claims", calls.first.last.fetch(:props)
      assert_equal identity.id, calls.first.last.fetch(:ids)
      assert_equal :image, calls.last.last
      assert_equal old_at.to_i, profile.details.fetch("checked_at")
      assert_equal facts, profile.details.slice("descriptions", "citizenships")
      assert_equal CatalogPersonProfile::PORTRAIT_RETRY_VERSION, profile.details.fetch("portrait_retry_version")
      assert profile.portrait
      assert_equal prior, JSON.parse(checkpoint.read)
      assert_equal({ attempted: 0, recovered: 0, skipped: 2, stopped: false }, repair.call.fetch(:portrait_retry))
      assert_equal 3, calls.size
      assert_raises(ArgumentError) { DailyCatalogEnrichment.new(@source, client: client).call(person_portrait_retry: [identity.id], requests: 19) }
      get catalog_home_path, headers: { "Accept-Language" => "es" }
      assert_select "#home-directors img[src=?]", catalog_person_portrait_path(provider: "wikidata", id: identity.id)
    ensure
      FileUtils.rm_f(checkpoint) if checkpoint
    end
  ensure
    FileUtils.rm_rf(Rails.root.join("storage", "person-profiles", identity.id)) if identity
  end

  test "v2 tracked-thumbnail recovery accepts only previously attempted featured people and never rearms either version" do
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654325")
    other = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654326")
    @film.record_catalog_metadata("wikidata", { "credits" => { "director" => [
      credit(identity.id, "Tracked fixture").merge("gender_claims" => ["Q6581072"])
    ] } })
    @other.record_catalog_metadata("wikidata", { "credits" => { "director" => [
      credit(other.id, "Unattempted fixture").merge("gender_claims" => ["Q6581097"])
    ] } })
    featured = CatalogPeople.new(items: Movie.in_source(@source), collections: CatalogGroup.in_source(@source)).featured_directors.map(&:identity)
    assert_includes featured, identity
    assert_includes featured, other
    profile = CatalogPersonProfile.new(identity)
    unattempted = CatalogPersonProfile.new(other)
    checked_at = 2.hours.ago.change(usec: 0)
    facts = { "descriptions" => { "es" => "Biografía existente" }, "citizenships" => {},
      "biographies" => { "es" => { "text" => "Realizó películas de prueba.", "title" => "Ficha de prueba", "revision" => 123 } },
      "biography_checked_at" => checked_at.to_i }
    v1 = CatalogPersonProfile::PORTRAIT_RETRY_VERSION
    v2 = CatalogPersonProfile::PORTRAIT_TRACKER_RETRY_VERSION
    assert profile.store(facts.merge("portrait_retry_version" => v1), at: checked_at)
    assert unattempted.store(facts, at: checked_at)
    assert_equal v1, profile.details.fetch("portrait_retry_version")
    calls = []
    client = Object.new
    filename = "Example.png"
    clean = "https://thumb.wikimedia.org/wikipedia/commons/thumb/7/70/Example.png/500px-Example.png"
    query = "utm_source=commons.wikimedia.org&utm_campaign=imageinfo&utm_content=thumbnail"
    client.define_singleton_method(:get) do |url, **params|
      calls << [url, params]
      if url.include?("www.wikidata.org")
        { "entities" => { identity.id => { "id" => identity.id, "claims" => { "P18" => [{ "rank" => "normal", "mainsnak" => { "snaktype" => "value", "datavalue" => { "value" => filename } } }] } } } }
      else
        { "query" => { "pages" => [{ "title" => "File:#{filename}", "ns" => 6, "imageinfo" => [{ "mime" => "image/png", "thumburl" => "#{clean}?#{query}",
          "extmetadata" => { "LicenseShortName" => { "value" => "Public domain" }, "Copyrighted" => { "value" => "False" }, "Artist" => { "value" => "Fixture author" } } }] }] } }
      end
    end
    Tempfile.create(["tracked-thumbnail-synthetic", ".png"]) do |image|
      assert system("ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "color=blue:size=16x24", "-frames:v", "1", "-threads", "1", image.path, out: File::NULL, err: File::NULL)
      client.define_singleton_method(:get_image) { |url| calls << [url, :image]; File.binread(image.path) }
      repair = ->(version) { DailyCatalogEnrichment.new(@source, client: client).call(person_portrait_retry: [identity.id, other.id, "Q9999999"], person_portrait_retry_version: version, requests: 6, seconds: 60) }
      result = repair.call(v2)
      assert_equal({ attempted: 1, recovered: 1, skipped: 2, stopped: false }, result.fetch(:portrait_retry))
      assert_equal({ "wikidata" => 3 }, result.fetch(:requests))
      assert_equal 0, result.fetch(:inspected)
      assert_equal [clean, :image], calls.last
      assert_equal checked_at.to_i, profile.details.fetch("checked_at")
      assert_equal v2, profile.details.fetch("portrait_retry_version")
      assert_equal facts, profile.details.slice("descriptions", "citizenships", "biographies", "biography_checked_at")
      assert_nil unattempted.details["portrait_retry_version"]
      assert profile.portrait
      assert_equal({ attempted: 0, recovered: 0, skipped: 3, stopped: false }, repair.call(v2).fetch(:portrait_retry))
      assert_equal 3, calls.size
      assert_equal({ attempted: 0, recovered: 0, skipped: 1, stopped: false }, DailyCatalogEnrichment.new(@source, client: client).call(person_portrait_retry: [identity.id], requests: 3, seconds: 60).fetch(:portrait_retry))
      assert_equal 3, calls.size
      assert_raises(ArgumentError) { repair.call("arbitrary") }
      assert_raises(ArgumentError) { DailyCatalogEnrichment.new(@source, client: client).call(person_portrait_retry_version: v2) }
      get catalog_home_path, headers: { "Accept-Language" => "es" }
      assert_select "#home-directors img[src=?]", catalog_person_portrait_path(provider: "wikidata", id: identity.id)
    end
  ensure
    [identity, other].compact.each { |person| FileUtils.rm_rf(Rails.root.join("storage", "person-profiles", person.id)) }
    FileUtils.rm_f(Rails.root.join("storage", "catalog-enrichment-#{@source.key}.json"))
  end

  test "v3 unscaled recovery only consumes an eligible v2 marker and preserves verified biography" do
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654327")
    other = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654328")
    @film.record_catalog_metadata("wikidata", { "credits" => { "director" => [credit(identity.id, "Unscaled fixture").merge("gender_claims" => ["Q6581072"])] } })
    @other.record_catalog_metadata("wikidata", { "credits" => { "director" => [credit(other.id, "Only v1 fixture").merge("gender_claims" => ["Q6581097"])] } })
    profile = CatalogPersonProfile.new(identity)
    only_v1 = CatalogPersonProfile.new(other)
    checked_at = 2.hours.ago.change(usec: 0)
    v2 = CatalogPersonProfile::PORTRAIT_TRACKER_RETRY_VERSION
    v3 = CatalogPersonProfile::PORTRAIT_UNSCALED_RETRY_VERSION
    facts = { "descriptions" => { "es" => "Biografía existente" }, "citizenships" => {},
      "biographies" => { "es" => { "text" => "Realizó películas de prueba.", "title" => "Ficha de prueba", "revision" => 123 } },
      "biography_checked_at" => checked_at.to_i }
    assert profile.store(facts.merge("portrait_retry_version" => v2), at: checked_at)
    assert only_v1.store(facts.merge("portrait_retry_version" => CatalogPersonProfile::PORTRAIT_RETRY_VERSION), at: checked_at)
    calls = []
    client = Object.new
    filename = "Example.png"
    clean = "https://upload.wikimedia.org/wikipedia/commons/7/70/Example.png"
    query = "utm_source=commons.wikimedia.org&utm_campaign=imageinfo&utm_content=thumbnail_unscaled"
    Tempfile.create(["unscaled-fixture", ".png"]) do |image|
      assert system("ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "color=blue:size=16x24", "-frames:v", "1", "-threads", "1", image.path, out: File::NULL, err: File::NULL)
      bytes = File.binread(image.path)
      client.define_singleton_method(:get) do |url, **params|
        calls << [url, params]
        if url.include?("www.wikidata.org")
          { "entities" => { identity.id => { "id" => identity.id, "claims" => { "P18" => [{ "rank" => "normal", "mainsnak" => { "snaktype" => "value", "datavalue" => { "value" => filename } } }] } } } }
        else
          { "query" => { "pages" => [{ "title" => "File:#{filename}", "ns" => 6, "imageinfo" => [{ "mime" => "image/png", "thumburl" => "#{clean}?#{query}", "size" => bytes.bytesize, "width" => 16, "height" => 24,
            "extmetadata" => { "LicenseShortName" => { "value" => "CC BY 2.0" }, "LicenseUrl" => { "value" => "https://creativecommons.org/licenses/by/2.0" },
              "Artist" => { "value" => "Fixture author" } } }] }] } }
        end
      end
      client.define_singleton_method(:get_unscaled_image) { |descriptor| calls << [descriptor.url, :unscaled]; bytes }
      repair = ->(version) { DailyCatalogEnrichment.new(@source, client: client).call(person_portrait_retry: [identity.id, other.id, "Q9999999"], person_portrait_retry_version: version, requests: 6, seconds: 60) }
      result = repair.call(v3)
      assert_equal({ attempted: 1, recovered: 1, skipped: 2, stopped: false }, result.fetch(:portrait_retry))
      assert_equal({ "wikidata" => 3 }, result.fetch(:requests))
      assert_equal "url|mime|extmetadata|size", calls[1].last.fetch(:iiprop)
      assert_equal [clean, :unscaled], calls.last
      assert_equal v3, profile.details.fetch("portrait_retry_version")
      assert_equal checked_at.to_i, profile.details.fetch("checked_at")
      assert_equal facts, profile.details.slice("descriptions", "citizenships", "biographies", "biography_checked_at")
      assert_equal "CC BY 2.0", profile.portrait.fetch("license")
      assert_equal({ attempted: 0, recovered: 0, skipped: 3, stopped: false }, repair.call(v3).fetch(:portrait_retry))
      assert_equal 3, calls.size
      get catalog_home_path, headers: { "Accept-Language" => "es" }
      assert_select "#home-directors img[src=?]", catalog_person_portrait_path(provider: "wikidata", id: identity.id)
    end
  ensure
    [identity, other].compact.each { |person| FileUtils.rm_rf(Rails.root.join("storage", "person-profiles", person.id)) }
    FileUtils.rm_f(Rails.root.join("storage", "catalog-enrichment-#{@source.key}.json"))
  end

  test "explicit portrait repair preserves no-result marker and never retries absent P18" do
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654324")
    @film.record_catalog_metadata("wikidata", { "credits" => { "director" => [credit(identity.id, "No image director").merge("gender_claims" => ["Q6581072"])] } })
    profile = CatalogPersonProfile.new(identity)
    assert profile.store({ "descriptions" => { "es" => "Existing" }, "citizenships" => {} })
    calls = []
    client = Object.new
    def client.available?(_) = true
    client.define_singleton_method(:get) { |url, **params| calls << [url, params]; { "entities" => { identity.id => { "id" => identity.id, "claims" => {} } } } }
    importer = CatalogPersonProfilesImport.new(@source, client: client)
    assert_equal({ attempted: 1, recovered: 0, skipped: 0, stopped: false }, importer.retry_portraits([identity.id]))
    assert_equal CatalogPersonProfile::PORTRAIT_RETRY_VERSION, profile.details.fetch("portrait_retry_version")
    assert_equal({ attempted: 0, recovered: 0, skipped: 1, stopped: false }, importer.retry_portraits([identity.id]))
    assert_equal 1, calls.size
    assert_equal({ attempted: 1, recovered: 0, skipped: 0, stopped: false }, importer.retry_portraits([identity.id], version: CatalogPersonProfile::PORTRAIT_TRACKER_RETRY_VERSION))
    assert_equal CatalogPersonProfile::PORTRAIT_TRACKER_RETRY_VERSION, profile.details.fetch("portrait_retry_version")
    assert_equal({ attempted: 0, recovered: 0, skipped: 1, stopped: false }, importer.retry_portraits([identity.id], version: CatalogPersonProfile::PORTRAIT_TRACKER_RETRY_VERSION))
    assert_equal 2, calls.size
    assert_equal({ attempted: 1, recovered: 0, skipped: 0, stopped: false }, importer.retry_portraits([identity.id], version: CatalogPersonProfile::PORTRAIT_UNSCALED_RETRY_VERSION))
    assert_equal CatalogPersonProfile::PORTRAIT_UNSCALED_RETRY_VERSION, profile.details.fetch("portrait_retry_version")
    assert_equal({ attempted: 0, recovered: 0, skipped: 1, stopped: false }, importer.retry_portraits([identity.id], version: CatalogPersonProfile::PORTRAIT_UNSCALED_RETRY_VERSION))
    assert_equal 3, calls.size
    assert_equal "Existing", profile.description(locale: "es")
  ensure
    FileUtils.rm_rf(Rails.root.join("storage", "person-profiles", identity.id)) if identity
  end

  test "featured directors diversify identical complete filmographies without merging people or surnames" do
    isolate_featured_people
    @film.store_manual_metadata!("credits" => { "director" => [] })
    shared = [credit("Q8001", "Ana Shared").merge("gender_claims" => ["Q6581072"]), credit("Q8002", "Bea Shared").merge("gender_claims" => ["Q6581072"])]
    3.times { |index| film("Co-direction #{index}").record_catalog_metadata("wikidata", { "credits" => { "director" => shared } }) }
    solo = credit("Q8003", "Carla Shared").merge("gender_claims" => ["Q6581072"])
    2.times { |index| film("Solo #{index}").record_catalog_metadata("wikidata", { "credits" => { "director" => [solo] } }) }
    fourth = credit("Q8004", "Dora Else").merge("gender_claims" => ["Q6581072"])
    film("Different").record_catalog_metadata("wikidata", { "credits" => { "director" => [fourth] } })
    get catalog_home_path
    assert_equal %w[Q8001 Q8003 Q8004], css_select("#home-directors a.media-card").map { |link| link["href"].split("/").last.split("?").first }
    get catalog_person_path(provider: "wikidata", id: "Q8002", rol: "director")
    assert_response :success
    assert_select ".media-card", count: 3
  end

  test "daily enriches existing public person biography without repeating their portrait or citizenship and shows attributed excerpt" do
    isolate_featured_people
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654325")
    @film.record_catalog_metadata("wikidata", { "credits" => { "director" => [credit(identity.id, "Biography director").merge("gender_claims" => ["Q6581072"])] } })
    profile = CatalogPersonProfile.new(identity)
    old_at = 2.hours.ago.change(usec: 0)
    facts = { "descriptions" => { "es" => "Directora" }, "citizenships" => { "es" => [{ "name" => "País", "qid" => "Q3" }] } }
    assert profile.store(facts.merge("identity_facts" => {}, "identity_facts_checked_at" => old_at.to_i, "identity_facts_version" => 2), at: old_at)
    excerpt = "La persona dirigió obras independientes durante su primera etapa en el cine. Con sus películas posteriores exploró el conflicto entre tradición y modernidad."
    calls = []
    client = Object.new
    client.define_singleton_method(:get) do |url, **params|
      calls << [url, params]
      if url.include?("wikidata.org")
        { "entities" => { identity.id => { "id" => identity.id, "sitelinks" => { "eswiki" => { "site" => "eswiki", "title" => "Persona fixture" }, "enwiki" => { "site" => "enwiki", "title" => "Fixture person" } } } } }
      else
        { "query" => { "pages" => [{ "ns" => 0, "title" => "Persona fixture", "lastrevid" => 123456, "pageprops" => { "wikibase_item" => identity.id }, "extract" => excerpt }] } }
      end
    end
    runner = ->(cap) do
      time = 0.0
      budget = CatalogLookupBudget.new(client: client, limits: { "wikidata" => 1, "wikipedia" => 2 }, total_limit: cap,
        seconds: 30, monotonic: -> { time }, sleeper: ->(delay) { time += delay })
      DailyCatalogEnrichment.new(@source, budget: budget).call(person_profiles: true)
    end
    assert_equal 0, runner.call(1).fetch(:person_profiles)
    assert_equal 1, calls.size
    assert profile.biography_due?
    assert_nil profile.details["biography_checked_at"]
    assert_nil profile.biography(locale: "es")
    assert_equal 1, runner.call(2).fetch(:person_profiles)
    assert_equal 3, calls.size
    assert profile.biography_due?
    assert_equal ["es"], profile.details.fetch("biographies").keys
    assert_nil profile.details["biography_checked_at"]
    assert_equal 1, runner.call(3).fetch(:person_profiles)
    assert_equal 6, calls.size
    refute profile.biography_due?
    assert_equal %w[en es], profile.details.fetch("biographies").keys.sort
    assert_equal "sitelinks", calls.first.last.fetch(:props)
    assert_equal old_at.to_i, profile.details.fetch("checked_at")
    assert_equal facts, profile.details.slice("descriptions", "citizenships")
    assert_equal 0, runner.call(3).fetch(:person_profiles)
    assert_equal 6, calls.size
    get catalog_home_path, headers: { "Accept-Language" => "es" }
    assert_select "#home-directors .person-description", count: 0
    assert_select "#home-directors a[href=?]", "https://es.wikipedia.org/w/index.php?oldid=123456", count: 0
    assert_select "#home-directors a.media-card[href=?]", catalog_person_path(provider: "wikidata", id: identity.id, rol: "director"), count: 1
    get catalog_person_path(provider: "wikidata", id: identity.id), headers: { "Accept-Language" => "es" }
    assert_select ".person-description", text: excerpt
    assert_select "a[href=?]", "https://es.wikipedia.org/w/index.php?oldid=123456", text: "Wikipedia", count: 1
    assert_select "a[href=?]", "https://creativecommons.org/licenses/by-sa/4.0/", text: "CC BY-SA 4.0"
    assert_equal 6, calls.size
  ensure
    FileUtils.rm_rf(Rails.root.join("storage", "person-profiles", identity.id)) if identity
    FileUtils.rm_f(Rails.root.join("storage", "catalog-enrichment-#{@source.key}.json"))
  end

  test "daily updates native name and dates on a fresh legacy profile without repeating biography or portrait" do
    isolate_featured_people
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654326")
    @film.record_catalog_metadata("wikidata", { "credits" => { "director" => [credit(identity.id, "Identity fixture").merge("gender_claims" => ["Q6581072"])] } })
    profile = CatalogPersonProfile.new(identity)
    old_at = 2.hours.ago.change(usec: 0)
    facts = { "descriptions" => { "es" => "Directora" }, "citizenships" => { "es" => [{ "qid" => "Q30", "name" => "Ciudadanía anterior" }] }, "biographies" => {}, "biography_checked_at" => old_at.to_i }
    assert profile.store(facts, at: old_at)
    assert_equal ["Ciudadanía anterior"], profile.citizenships(locale: "es") # legacy cache remains readable
    stale = { "qid" => "Q30", "code" => "US", "names" => { "es" => "Ciudadanía anterior" }, "property" => "P297", "relation" => "P27" }
    current = stale.merge("qid" => "Q10", "code" => "JP", "names" => { "es" => "País uno" })
    facts["citizenships"]["es"] << { "qid" => "Q10", "name" => "País uno" }
    assert profile.store(facts.merge("identity_facts" => { "citizenship_qids" => %w[Q10 Q30] }, "identity_facts_checked_at" => old_at.to_i,
      "citizenship_flags" => [stale, current], "citizenship_flag_checked_at" => old_at.to_i), at: old_at)
    assert_equal %w[US JP], profile.citizenship_flags.pluck("code")
    assert_nil profile.native_name
    assert_empty profile.life_dates
    assert profile.native_label_due?
    calls = []
    labels = nil
    client = Object.new
    native = { "rank" => "normal", "mainsnak" => { "property" => "P1559", "datatype" => "monolingualtext", "snaktype" => "value",
      "datavalue" => { "type" => "monolingualtext", "value" => { "language" => "ja", "text" => "架空人物" } } } }
    alternate = native.deep_dup
    alternate["mainsnak"]["datavalue"]["value"]["text"] = "架空人名"
    birth = { "rank" => "normal", "mainsnak" => { "property" => "P569", "datatype" => "time", "snaktype" => "value",
      "datavalue" => { "type" => "time", "value" => { "time" => "+1912-03-23T00:00:00Z", "precision" => 11,
        "timezone" => 0, "before" => 0, "after" => 0, "calendarmodel" => "http://www.wikidata.org/entity/Q1985727" } } } }
    citizenship = ->(qid) { { "rank" => "normal", "mainsnak" => { "property" => "P27", "datatype" => "wikibase-item", "snaktype" => "value",
      "datavalue" => { "type" => "wikibase-entityid", "value" => { "id" => qid, "entity-type" => "item" } } } } }
    country = ->(qid, code, name) { { "id" => qid, "labels" => { "es" => { "value" => name } }, "claims" => { "P297" => [{ "rank" => "normal", "mainsnak" => {
      "property" => "P297", "datatype" => "external-id", "snaktype" => "value", "datavalue" => { "type" => "string", "value" => code } } }] } } }
    client.define_singleton_method(:get) do |url, **params|
      calls << [url, params]
      if params[:ids] == identity.id
        { "entities" => { identity.id => { "id" => identity.id, "labels" => labels, "claims" => { "P1559" => [native, alternate], "P569" => [birth], "P27" => [citizenship.call("Q10"), citizenship.call("Q20")] } } } }
      else
        { "entities" => { "Q10" => country.call("Q10", "JP", "País uno"), "Q20" => country.call("Q20", "AR", "País dos") } }
      end
    end
    runner = -> { DailyCatalogEnrichment.new(@source, client: client).call(person_profiles: true, requests: 1, seconds: 30) }
    assert_equal 1, runner.call.fetch(:person_profiles)
    assert_equal 1, calls.size
    assert_equal "claims|labels", calls.first.last.fetch(:props)
    assert_equal identity.id, calls.first.last.fetch(:ids)
    assert_nil profile.native_name
    assert profile.native_label_due?
    assert_equal "23/03/1912", profile.life_date(event: :birth)
    assert_nil profile.life_date(event: :death)
    assert_equal old_at.to_i, profile.details.fetch("checked_at")
    assert_equal facts.except("citizenships"), profile.details.slice(*facts.except("citizenships").keys)
    assert_equal ["País uno"], profile.citizenships(locale: "es")
    assert_equal ["Q10"], profile.details.fetch("citizenships").fetch("es", []).pluck("qid")
    refute profile.identity_facts_due?
    assert profile.citizenship_flag_due?
    assert_equal ["JP"], profile.citizenship_flags.pluck("code")
    assert_equal 1, runner.call.fetch(:person_profiles)
    assert_equal 2, calls.size
    assert_equal "Q10|Q20", calls.last.last.fetch(:ids)
    assert_equal "labels|claims", calls.last.last.fetch(:props)
    assert_equal [{ "code" => "AR", "name" => "País dos" }, { "code" => "JP", "name" => "País uno" }], profile.citizenship_flags(locale: "es")
    assert_equal ["País uno", "País dos"], profile.citizenships(locale: "es")
    assert_equal facts.except("citizenships"), profile.details.slice(*facts.except("citizenships").keys)
    refute profile.citizenship_flag_due?
    assert profile.native_label_due?
    labels = { "ja" => { "language" => "ja", "value" => "架空人物" } }
    assert_equal 1, runner.call.fetch(:person_profiles)
    assert_equal 3, calls.size
    assert_equal "架空人物", profile.native_name
    assert_equal "label", profile.details.dig("identity_facts", "native_name", "selection")
    assert_equal 2, profile.details.fetch("identity_facts_version")
    assert_equal "ja", profile.native_name_language
    refute profile.native_label_due?
    assert_equal 0, runner.call.fetch(:person_profiles)
    get catalog_home_path, headers: { "Accept-Language" => "es" }
    assert_select "#home-directors .director-card .person-flag[title='País dos'][aria-hidden=true]", text: "🇦🇷"
    assert_select "#home-directors .director-card .person-flag[title='País uno'][aria-hidden=true]", text: "🇯🇵"
    assert_select "#home-directors .director-card .person-flags .sr-only", count: 2
    assert_select "#home-directors .director-card .person-native-name, #home-directors .director-card .person-life-date, #home-directors .director-card .person-description", count: 0
    assert_select "#home-directors .director-card .card-meta", count: 0
    get catalog_person_path(provider: "wikidata", id: identity.id), headers: { "Accept-Language" => "es" }
    assert_select ".person-native-name", text: "架空人物"
    assert_select ".person-life-date", text: "Nacimiento: 23/03/1912"
    assert_select ".person-life-date", count: 1
    assert_equal 3, calls.size
  ensure
    FileUtils.rm_rf(Rails.root.join("storage", "person-profiles", identity.id)) if identity
    FileUtils.rm_f(Rails.root.join("storage", "catalog-enrichment-#{@source.key}.json"))
  end

  test "full import with malformed labels does not repeat the person lookup in the same run" do
    isolate_featured_people
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654327")
    @film.record_catalog_metadata("wikidata", { "credits" => { "director" => [credit(identity.id, "Full profile fixture").merge("gender_claims" => ["Q6581072"])] } })
    profile = CatalogPersonProfile.new(identity)
    native = ->(text) { { "rank" => "normal", "mainsnak" => { "property" => "P1559", "datatype" => "monolingualtext", "snaktype" => "value", "datavalue" => { "type" => "monolingualtext", "value" => { "language" => "ja", "text" => text } } } } }
    citizenship = { "rank" => "normal", "mainsnak" => { "property" => "P27", "datatype" => "wikibase-item", "snaktype" => "value", "datavalue" => { "type" => "wikibase-entityid", "value" => { "id" => "Q10", "entity-type" => "item" } } } }
    code = { "rank" => "normal", "mainsnak" => { "property" => "P297", "datatype" => "external-id", "snaktype" => "value", "datavalue" => { "type" => "string", "value" => "JP" } } }
    calls = []
    client = Object.new
    client.define_singleton_method(:get) do |_, **params|
      calls << params
      if params[:ids] == "Q10"
        { "entities" => { "Q10" => { "id" => "Q10", "labels" => { "es" => { "value" => "País" } }, "claims" => { "P297" => [code] } } } }
      else
        { "entities" => { identity.id => { "id" => identity.id, "labels" => { "ja" => nil }, "claims" => { "P1559" => [native.call("架空人"), native.call("架空仁")], "P27" => [citizenship] }, "descriptions" => { "es" => { "value" => "Directora" } }, "sitelinks" => {} } } }
      end
    end
    DailyCatalogEnrichment.new(@source, client: client).call(person_profiles: true, requests: 3, seconds: 30)
    assert_equal [identity.id, "Q10"], calls.reject { |call| call[:props] == "sitelinks" }.pluck(:ids)
    assert_equal ["JP"], profile.citizenship_flags.pluck("code")
    refute profile.citizenship_flag_due?
    refute profile.identity_facts_due?
    assert profile.native_label_due?
    assert_nil profile.native_name
    assert_equal "Directora", profile.description(locale: "es")
  ensure
    FileUtils.rm_rf(Rails.root.join("storage", "person-profiles", identity.id)) if identity
    FileUtils.rm_f(Rails.root.join("storage", "catalog-enrichment-#{@source.key}.json"))
  end

  test "daily profile enrichment includes featured cast under the same two-person shared budget" do
    isolate_featured_people
    @film.store_manual_metadata!("credits" => { "director" => [] })
    actor = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q987654340")
    @series.store_manual_metadata!("credits" => { "cast" => [credit(actor.id, "Actor fixture")] })
    calls = []
    client = Object.new
    client.define_singleton_method(:get) do |_, **params|
      calls << params
      { "entities" => { actor.id => { "id" => actor.id, "descriptions" => { "es" => { "value" => "Actor de prueba" } }, "claims" => {} } } }
    end
    DailyCatalogEnrichment.new(@source, client: client).call(person_profiles: true, requests: 1, seconds: 30)
    assert_equal [actor.id], calls.pluck(:ids)
    assert_equal "Actor de prueba", CatalogPersonProfile.new(actor).description(locale: "es")
    get catalog_person_path(provider: "wikidata", id: actor.id, rol: "cast"), headers: { "Accept-Language" => "es" }
    assert_response :success
    assert_select ".person-description", text: "Actor de prueba"
    assert_equal 1, calls.size
  ensure
    FileUtils.rm_rf(Rails.root.join("storage", "person-profiles", actor.id)) if actor
    FileUtils.rm_f(Rails.root.join("storage", "catalog-enrichment-#{@source.key}.json"))
  end

  test "daily shared person cap rotates failed attempts durably across different runs and modes" do
    isolate_featured_people
    identities = %w[Q987654371 Q987654372 Q987654373 Q987654374]
    credits = identities.map.with_index { |qid, index| credit(qid, "Person #{index}") }
    @film.record_catalog_metadata("wikidata", { "credits" => { "director" => [credits[0]], "cast" => [credits[0], credits[1]] } })
    @other.store_manual_metadata!("credits" => { "director" => [credits[2]], "cast" => [credits[3]] })
    calls = []
    durable_attempts = []
    checkpoint = Rails.root.join("storage", "catalog-enrichment-#{@source.key}.json")
    fail_transport = false
    client = Object.new
    client.define_singleton_method(:get) do |_, **params|
      calls << params[:ids]
      durable_attempts << JSON.parse(checkpoint.read).dig("person_profiles", "after", "0")
      raise CatalogMetadataClient::Unavailable.new("fixture failure", status: 500) if fail_transport
      { "entities" => {} } # explicitly malformed/missing person response: stays due
    end
    runner = ->(cap) do
      time = 0.0
      budget = CatalogLookupBudget.new(client: client, limits: { "wikidata" => cap }, total_limit: cap,
        seconds: 30, monotonic: -> { time }, sleeper: ->(delay) { time += delay })
      DailyCatalogEnrichment.new(@source, budget: budget).call(person_profiles: true)
    end
    assert_equal 0, runner.call(5).fetch(:person_profiles)
    assert_equal identities.first(2), calls
    first_cursor = JSON.parse(checkpoint.read).fetch("person_profiles")
    assert CatalogPersonProfileSchedule.valid_checkpoint?(first_cursor)
    DailyCatalogEnrichment.new(@source, client: client).call(music_only: true, requests: 1)
    assert_equal first_cursor, JSON.parse(checkpoint.read).fetch("person_profiles")
    DailyCatalogEnrichment.new(@source, client: client).call(person_portrait_retry: ["Q999999999"], requests: 1, seconds: 30)
    assert_equal first_cursor, JSON.parse(checkpoint.read).fetch("person_profiles")
    DailyCatalogEnrichment.new(@source, client: client).call(album_id: 987654374, requests: 1)
    assert_equal first_cursor, JSON.parse(checkpoint.read).fetch("person_profiles")
    DailyCatalogEnrichment.new(@source, client: client).call(requests: 1)
    assert_equal first_cursor, JSON.parse(checkpoint.read).fetch("person_profiles")
    assert_equal 0, runner.call(1).fetch(:person_profiles)
    assert_equal identities.first(3), calls
    fail_transport = true
    assert_equal 0, runner.call(1).fetch(:person_profiles)
    assert_equal identities, calls
    assert_nil CatalogPersonProfile.new(ScreenPersonIdentity.parse("provider" => "wikidata", "id" => identities.last)).details["checked_at"]
    fail_transport = false
    assert_equal 0, runner.call(1).fetch(:person_profiles)
    assert_equal identities + [identities.first], calls
    assert_equal calls, durable_attempts
    assert_operator checkpoint.size, :<, 4096
  ensure
    FileUtils.rm_f(checkpoint) if checkpoint
    Array(identities).each { |qid| FileUtils.rm_rf(Rails.root.join("storage", "person-profiles", qid)) }
  end

  test "featured profile enrichment interleaves distinct people across roles and never duplicates a shared identity" do
    isolate_featured_people
    direction = credit("Q987654350", "A Direction")
    acting = credit("Q987654351", "B Actor")
    both = credit("Q987654352", "C Both")
    another = credit("Q987654353", "D Actor")
    @film.record_catalog_metadata("wikidata", { "credits" => { "director" => [direction], "cast" => [acting, both] } })
    @other.store_manual_metadata!("credits" => { "director" => [both], "cast" => [acting, another] })
    @series.store_manual_metadata!("credits" => { "cast" => [both, another] })
    people = CatalogPeople.new(items: MediaItem.in_source(@source), collections: CatalogGroup.in_source(@source))
    assert_equal %w[Q987654350 Q987654351 Q987654352 Q987654353], people.featured_people.map { |person| person.identity.id }
  end

  private

  def isolate_featured_people
    @other.store_manual_metadata!("credits" => { "director" => [] })
    @series.store_manual_metadata!("credits" => { "cast" => [] })
  end

  def film(title, **attributes)
    MediaItem.create!({ source_key: @source.key, kind: "movie", category: "Películas", title: title,
      relative_path: "Películas/#{title}.mp4", search_text: MediaText.normalize(title),
      byte_size: 1, file_modified_at: Time.current, scan_token: "test" }.merge(attributes))
  end

  def credit(qid, name, role = nil)
    { "name" => name, "role" => role, "person" => { "provider" => "wikidata", "id" => qid } }.compact
  end

  def register(entry, group, qid, name, role = nil)
    entry.record_catalog_metadata("wikidata", { "credits" => { group => [credit(qid, name, role)] } })
  end
end
