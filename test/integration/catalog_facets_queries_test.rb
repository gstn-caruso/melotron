require "test_helper"
require "tmpdir"

class CatalogFacetsQueriesTest < ActionDispatch::IntegrationTest
  test "closed advanced filters and displayed cards load metadata identities in batches" do
    previous = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("facet-queries") do |directory|
      ENV["MELOTRON_MEDIA_SOURCE"] = directory
      source = MediaSource.new
      create_entries(source, 1)
      post sign_in_path, params: { profile_id: Profile.create!(name: "Query test").id }
      routes = %w[movies series concerts]
      single = routes.to_h { |type| [type, identity_queries(type)] }
      create_entries(source, 2..20)
      many = routes.to_h { |type| [type, identity_queries(type)] }

      routes.each do |type|
        assert_operator many.fetch(type), :<=, single.fetch(type) + 1,
          "#{type}: queries for one title #{single[type]}, for 20 titles #{many[type]}"
      end
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = previous
  end

  private

  def identity_queries(type)
    count = 0
    observer = lambda do |*, payload|
      if !payload[:cached] && payload[:sql].match?(/\bFROM "(?:imdb_title_matches|imdb_match_decisions)"/i)
        count += 1
      end
    end
    ActiveSupport::Notifications.subscribed(observer, "sql.active_record") do
      get browse_path(tipo: type)
      assert_response :success
      assert_select "details.catalog-advanced-filters:not([open])"
    end
    count
  end

  def create_entries(source, numbers)
    Array(numbers).each do |index|
      series = MediaCollection.create!(source_key: source.key, kind: "series", category: "Series",
        relative_path: "Series/Serie #{index}", title: "Serie #{index}", search_text: "serie", year: 1999, scan_token: "test")
      metadata(series, "tt#{2_000_000 + index}")
      %w[movie episode video].each_with_index do |kind, offset|
        category = { "movie" => "Películas", "episode" => "Series", "video" => "Recitales" }.fetch(kind)
        path = kind == "episode" ? "Series/Serie #{index}/S01E01.mp4" : "#{category}/Artista - Obra #{index} (1999).mp4"
        entry = MediaItem.create!(source_key: source.key, kind: kind, category: category, relative_path: path,
          title: "Obra #{index}", search_text: "obra", artist: "Artista", year: 1999, byte_size: 1,
          file_modified_at: Time.current, scan_token: "test", media_collection: (series if kind == "episode"),
          season: (1 if kind == "episode"), episode: (1 if kind == "episode"))
        metadata(entry, "tt#{3_000_000 + index * 10 + offset}")
      end
    end
  end

  def metadata(entry, imdb_id)
    entry.create_imdb_title_match!(imdb_id: imdb_id, media_identity: entry.imdb_match_identity, rating: 7.0)
    entry.record_catalog_metadata("cinemeta", { "imdb_id" => imdb_id, "countries" => ["Argentina"], "genres" => ["Drama"],
      "credits" => { "director" => [{ "name" => "Directora A" }], "artist" => [{ "name" => "Artista" }] } })
    if entry.respond_to?(:imdb_match_decisions)
      entry.imdb_match_decisions.create!(imdb_id: imdb_id, media_identity: entry.imdb_match_identity, status: "confirmed")
    end
  end
end
