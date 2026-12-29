require "test_helper"
require "tmpdir"

class ImdbCurrentRatingTest < ActionDispatch::IntegrationTest
  test "movie details show only the current verified rating and votes, not historical observations" do
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("imdb-current-ui") do |path|
      ENV["MELOTRON_MEDIA_SOURCE"] = path
      Pathname(path).join("Faro (2020).mp4").write("video")
      LibraryScan.new.call
      film = MediaItem.in_source(MediaSource.new).find_by!(title: "Faro")
      film.update!(imdb_id: "tt1000001", imdb_rating: 7.1)
      profile = Profile.create!(name: "Ana")
      film.rate_by(profile, 5)
      post sign_in_path, params: { profile_id: profile.id }
      observe("tt1000001", 9.8, 100)
      refresh("tt1000001" => [7.9, 110])
      get media_item_path(film), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".imdb-rating-history", count: 0
      assert_select ".film-score strong", text: "7,9/10"
      assert_select ".film-score strong", text: "9,8/10", count: 0
      assert_select ".film-score .imdb-votes", text: "110 votos"
      assert_select ".catalog-footer-imdb", text: /Information courtesy of IMDb/, count: 1
      assert_equal 1, ImdbRatingObservation.count
      assert_equal 5.0, film.media_ratings.find_by!(profile: profile).rating

      film.update!(imdb_id: "tt1000002")
      get media_item_path(film), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".film-score strong", text: "7,9/10", count: 0
      assert_select ".film-score .imdb-votes", count: 0
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
  end

  test "series current score does not replace independent episode scores or display a history" do
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("imdb-series-current-ui") do |path|
      ENV["MELOTRON_MEDIA_SOURCE"] = path
      folder = Pathname(path).join("Series/Estación (2021)")
      folder.mkpath
      folder.join("S01E01.mp4").write("video")
      LibraryScan.new.call
      series = MediaCollection.in_source(MediaSource.new).find_by!(title: "Estación")
      series.update!(imdb_id: "tt1000001")
      episode = series.media_items.sole
      episode.update!(imdb_id: "tt1000002")
      episode.create_imdb_title_match!(imdb_id: "tt1000002", media_identity: episode.imdb_match_identity, rating: 9.5)
      observe("tt1000001", 8.1, 50)
      refresh("tt1000001" => [8.2, 75], "tt1000002" => [9.9, 100])
      profile = Profile.create!(name: "Serie")
      post sign_in_path, params: { profile_id: profile.id }
      get media_collection_path(series), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".imdb-rating-history", count: 0
      assert_select ".film-score strong", text: "8,2/10"
      assert_equal 9.5, episode.reload.imdb_score
      get media_item_path(episode)
      assert_response :success
      assert_select ".imdb-rating-history", count: 0
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
  end

  private

  def observe(id, rating, votes)
    ImdbRatingObservation.create!(imdb_id: id, observed_on: Date.new(2026, 12, 25),
      observed_at: Time.utc(2026, 12, 25, 5), rating: rating, votes: votes)
  end

  def refresh(data)
    dataset = Object.new
    dataset.define_singleton_method(:ratings_for) { |ids, directory:| data.slice(*ids) }
    ImdbCurrentRatingsImport.new(MediaSource.new, dataset: dataset).refresh
  end
end
