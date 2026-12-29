require "test_helper"
require "tmpdir"
require "zlib"

class ImdbRatingsHistoryImportTest < ActiveSupport::TestCase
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

  test "captures real dates only once per title, excludes episodes and retains history when a rating is absent" do
    write_rows(["tt1000001\t7.8\t100", "tt1000002\t8.2\t20", "tt1000003\t9.1\t5", "tt1000004\t5.1\t4", "tt1000005\t6.7\t2", "tt1000006\t7.2\t30"])
    importer = ImdbRatingsHistoryImport.new(@source)
    travel_to Time.utc(2026, 12, 29, 5) do
      assert_equal 3, importer.refresh(directory: @folder)
      assert_equal 0, importer.refresh(directory: @folder)
    end
    assert_equal %w[tt1000001 tt1000002 tt1000006], ImdbRatingObservation.order(:imdb_id).pluck(:imdb_id)
    assert_equal [Date.new(2026, 12, 29)], ImdbRatingObservation.distinct.pluck(:observed_on)
    assert_equal 7.8, ImdbRatingObservation.find_by!(imdb_id: "tt1000001").rating.to_f
    assert_equal 100, ImdbRatingObservation.find_by!(imdb_id: "tt1000001").votes

    write_rows(["tt1000001\t7.9\t110", "tt1000006\t7.2\t30"])
    travel_to(Time.utc(2026, 12, 30, 5)) { assert_equal 2, importer.refresh(directory: @folder) }
    assert_equal 1, ImdbRatingObservation.where(imdb_id: "tt1000002").count
    assert_equal [7.8, 7.9], ImdbRatingObservation.where(imdb_id: "tt1000001").order(:observed_on).pluck(:rating).map(&:to_f)
    assert_equal 6.0, @matched.reload.official_imdb_match.rating
  end

  test "invalid or truncated dataset never publishes partial observations" do
    write_rows(["tt1000001\t7.8\t100", "truncated-row"])
    assert_raises(ImdbDataset::Unavailable) { ImdbRatingsHistoryImport.new(@source).refresh(directory: @folder) }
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
