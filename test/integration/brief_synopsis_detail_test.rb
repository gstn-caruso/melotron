require "test_helper"
require "tmpdir"

class BriefSynopsisDetailTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  setup do
    @previous = ENV["MELOTRON_BRIEF_SYNOPSIS_ENABLED"]
    ENV["MELOTRON_BRIEF_SYNOPSIS_ENABLED"] = "1"
    @source = MediaSource.new
    @profile = Profile.create!(name: "Synthetic brief")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  teardown { ENV["MELOTRON_BRIEF_SYNOPSIS_ENABLED"] = @previous }

  test "actual detail shows only current stored brief and no expansion; reads make no changes" do
    text = "Una protagonista descubre una señal. Su equipo investiga los indicios. Una decisión los enfrenta. " +
      ("Esto es una frase sintética añadida para la prueba. " * 20)
    film = MediaItem.create!(source_key: @source.key, kind: "movie", category: "Películas", title: "Synthetic brief",
      relative_path: "Fixture/Synopsis.mp4", search_text: "brief", scan_token: "test", byte_size: 1, file_modified_at: Time.current,
      description: text)
    assert_equal({ pending: 1, prepared: 0 }, BriefSynopsisBackfill.new(@source).call)
    assert_empty film.reload.brief_synopses
    assert_equal({ pending: 1, prepared: 1 }, BriefSynopsisBackfill.new(@source).call(apply: true, limit: 1))
    saved = film.reload.brief_synopses
    assert_no_changes -> { film.reload.brief_synopses } do
      get media_item_path(film)
      assert_response :success
      assert_select ".movie-overview .detail-description", text: "Una protagonista descubre una señal. Su equipo investiga los indicios. Una decisión los enfrenta."
      assert_select ".film-synopsis details", count: 0
      assert_select ".synopsis-more,.synopsis-less", count: 0
    end
    assert_equal text, film.reload.description
    assert_equal saved, film.brief_synopses
    assert_equal({ pending: 0, prepared: 0 }, BriefSynopsisBackfill.new(@source).call)
  end
  test "daily verified Wikipedia enrichment publishes brief after commit and retains full sourced text" do
    old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("brief-daily") do |directory|
      ENV["MELOTRON_MEDIA_SOURCE"] = directory
      source = MediaSource.new
      film = MediaItem.create!(source_key: source.key, kind: "movie", category: "Películas", title: "Daily fixture",
        relative_path: "Fixture/Daily.mp4", search_text: "daily", scan_token: "test", byte_size: 1, file_modified_at: Time.current)
      film.create_imdb_title_match!(imdb_id: "tt1234567", media_identity: film.imdb_match_identity)
      brief = "Una investigadora recibe un mensaje. Busca su origen. El hallazgo cambia su perspectiva."
      text = brief + (" El texto fuente de prueba conserva detalles adicionales." * 20)
      budget = Object.new
      def budget.available?(_) = true
      def budget.counts = {}
      def budget.cooldowns = {}
      movies = Object.new
      def movies.wikidata(entries) = entries.to_h { |entry| [entry.id, { "input_id" => entry.catalog_imdb_id, "imdb_id" => entry.catalog_imdb_id }] }
      wiki = Object.new
      wiki.define_singleton_method(:verified_synopses) do |_|
        { "url" => "https://es.wikipedia.org/wiki/Daily", "translations" => { "es" => { "text" => text, "article" => "Daily", "language" => "es" } } }
      end
      sources = Object.new
      def sources.verified_sources(entries) = entries.to_h { |entry| [entry.id, []] }
      assert_enqueued_jobs 1, only: PrepareBriefSynopsisJob do
        DailyCatalogEnrichment.new(source, budget: budget, movies: movies, wiki: wiki, film_sources: sources, music: Object.new).call(limit: 1)
      end
      assert_equal text, film.reload.imported_metadata.dig("wikipedia", "translations", "es", "text")
      assert_empty film.brief_synopses
      perform_enqueued_jobs(only: PrepareBriefSynopsisJob)
      assert_equal brief, film.reload.brief_synopses.fetch("es").fetch("text")
      get media_item_path(film), headers: { "Accept-Language" => "es-AR" }
      assert_response :success
      assert_select ".movie-overview .detail-description[lang=es]", text: brief
      assert_select ".synopsis-source a[href='https://es.wikipedia.org/wiki/Daily']", count: 1
      assert_select ".synopsis-more", count: 0
    ensure
      Rails.root.join("storage").glob("catalog-enrichment-#{source.key}.json*").each(&:delete) if source
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = old_source
  end

end
