require "test_helper"
require "tmpdir"
require "zlib"

class ImdbCurrentRatingsImportTest < ActiveSupport::TestCase
  setup do
    @source = MediaSource.new(location: "/test/imdb-history")
    @film = item("Faro", imdb_id: "tt1000001")
    @series = MediaCollection.create!(kind: "series", source_key: @source.key, relative_path: "series", category: "Series",
      title: "Estación", search_text: "estacion", scan_token: "test", imdb_id: "tt1000002")
    item("Capítulo", kind: "episode", imdb_id: "tt1000003", media_collection: @series)
    item("Ajena", source_key: "otra", imdb_id: "tt1000004")
    item("Retirada", available: false, imdb_id: "tt1000005")
    @matched = item("Vinculada")
    @matched.create_imdb_title_match!(imdb_id: "tt1000006", media_identity: @matched.imdb_match_identity, rating: 6.0)
    @folder = Pathname(Dir.mktmpdir("imdb-history"))
  end

  teardown { FileUtils.remove_entry(@folder) }

  test "refreshes only the current official ratings and votes without accumulating or deleting history" do
    prior = ImdbRatingObservation.create!(imdb_id: "tt1000001", observed_on: Date.new(2026, 12, 25),
      observed_at: Time.utc(2026, 12, 25, 5), rating: 5.5, votes: 80)
    @matched.record_catalog_metadata("imdb", { "genres" => ["Drama"], "match_identity" => @matched.imdb_match_identity,
      "num_votes" => 20, "url" => "https://www.imdb.com/title/tt1000006/" }, input_id: "tt1000006")
    initial_check = @matched.reload.imported_metadata.fetch("imdb").fetch("checked_at")
    write_rows(["tt1000001\t7.8\t100", "tt1000002\t8.2\t20", "tt1000003\t9.1\t5", "tt1000004\t5.1\t4", "tt1000005\t6.7\t2", "tt1000006\t7.2\t30"])
    importer = ImdbCurrentRatingsImport.new(@source)
    travel_to Time.utc(2026, 12, 29, 5) do
      assert_equal 3, importer.refresh(directory: @folder)
      assert_equal 0, importer.refresh(directory: @folder)
    end
    assert_equal 7.8, @film.reload.imdb_score
    assert_equal 100, @film.imported_metadata.dig("imdb", "num_votes")
    assert_equal 8.2, @series.reload.imdb_score
    assert_equal 7.2, @matched.reload.imdb_score
    assert_equal ["Drama"], @matched.imported_metadata.dig("imdb", "genres")
    assert_equal initial_check, @matched.imported_metadata.dig("imdb", "checked_at")
    assert_equal 1, ImdbTitleMatch.count
    assert_nil @film.reload.official_imdb_match
    assert_nil @series.reload.official_imdb_match
    write_rows(["tt1000001\t7.9\t110", "tt1000006\t7.2\t30"])
    travel_to(Time.utc(2026, 12, 30, 5)) { assert_equal 1, importer.refresh(directory: @folder) }
    assert_equal 8.2, @series.reload.imdb_score
    assert_equal 7.9, @film.reload.imdb_score
    assert_equal 110, @film.imported_metadata.dig("imdb", "num_votes")
    assert_equal [prior.id], ImdbRatingObservation.pluck(:id)
    assert_equal 5.5, prior.reload.rating.to_f
  end

  test "rejected local identity cannot reuse cached current public score" do
    write_rows(["tt1000001\t7.8\t100"])
    assert_equal 1, ImdbCurrentRatingsImport.new(@source).refresh(directory: @folder)
    assert_equal 7.8, @film.reload.imdb_score
    @film.imdb_match_decisions.create!(status: "rejected", imdb_id: "tt1000001", media_identity: @film.imdb_match_identity)
    assert_nil @film.reload.imdb_score
    assert_equal 0, ImdbCurrentRatingsImport.new(@source).refresh(directory: @folder)
    assert_empty ImdbRatingObservation.all
  end

  test "invalid or truncated dataset never publishes partial current ratings" do
    write_rows(["tt1000001\t7.8\t100", "truncated-row"])
    assert_raises(ImdbDataset::Unavailable) { ImdbCurrentRatingsImport.new(@source).refresh(directory: @folder) }
    assert_empty ImdbRatingObservation.all
    assert_nil @film.reload.official_imdb_match
    assert_equal 6.0, @matched.reload.official_imdb_match.rating
  end

  test "identity or availability changes while reading dataset cannot publish stale ratings" do
    film_id = @film.id
    dataset = Object.new
    dataset.define_singleton_method(:ratings_for) do |ids, directory:|
      raise unless ids.include?("tt1000001")
      film = MediaItem.find_by!(id: film_id)
      film.update!(imdb_id: "tt9999999")
      { "tt1000001" => [7.8, 100] }
    end
    assert_equal 0, ImdbCurrentRatingsImport.new(@source, dataset: dataset).refresh
    assert_nil @film.reload.official_imdb_match
    assert_empty ImdbRatingObservation.all
  end

  private

  def item(title, **attrs)
    MediaItem.create!({ source_key: @source.key, relative_path: "#{title}.mp4", kind: "movie", category: "Videos",
      title: title, search_text: title.downcase, scan_token: "test", byte_size: 1, file_modified_at: Time.current }.merge(attrs))
  end

  def write_rows(rows)
    Zlib::GzipWriter.open(@folder.join("title.ratings.tsv.gz")) do |file|
      file.puts("tconst\taverageRating\tnumVotes")
      file.puts(rows)
    end
  end
end
