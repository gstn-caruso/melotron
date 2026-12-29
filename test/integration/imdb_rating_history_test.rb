require "test_helper"
require "tmpdir"

class ImdbRatingHistoryTest < ActionDispatch::IntegrationTest
  test "film details show real observations, not the personal rating or invented history" do
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("imdb-history-ui") do |path|
      ENV["MELOTRON_MEDIA_SOURCE"] = path
      root = Pathname(path)
      root.join("Faro (2020).mp4").write("video")
      LibraryScan.new.call
      film = MediaItem.in_source(MediaSource.new).find_by!(title: "Faro")
      film.update!(imdb_id: "tt1000001", imdb_rating: 7.1)
      profile = Profile.create!(name: "Ana")
      film.rate_by(profile, 5)
      post sign_in_path, params: { profile_id: profile.id }

      get media_item_path(film), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".imdb-rating-history .imdb-history-state", text: "Todavía no hay observaciones de IMDb."
      assert_select ".imdb-rating-history svg", count: 0

      observe("tt1000001", Date.new(2026, 12, 25), 7.8, 100)
      get media_item_path(film), headers: { "Accept-Language" => "es" }
      assert_select ".imdb-rating-history .imdb-history-state", text: /Primera observación/
      assert_select ".imdb-rating-history svg", count: 0
      assert_select ".film-score strong", text: "7,8/10"

      observe("tt1000001", Date.new(2026, 12, 29), 7.9, 110)
      get media_item_path(film), headers: { "Accept-Language" => "es" }
      assert_select ".imdb-rating-history svg[role=img] polyline", count: 1
      assert_select ".imdb-rating-history time[datetime='2026-12-25']"
      assert_select ".imdb-rating-history time[datetime='2026-12-29']"
      assert_select ".imdb-rating-history tbody tr", count: 2
      assert_select ".film-score strong", text: "7,9/10"
      assert_select ".film-score .imdb-votes", text: "110 votos"
      assert_equal 7.1, film.reload.imdb_score
      assert_equal 5.0, film.media_ratings.find_by!(profile: profile).rating

      film.update!(imdb_id: "tt1000002")
      get media_item_path(film)
      assert_select ".imdb-rating-history svg", count: 0
      assert_select ".film-score strong", text: "7,1/10"
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
  end

  test "series use their own chronological history and episodes never inherit it" do
    original_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("imdb-series-history-ui") do |path|
      ENV["MELOTRON_MEDIA_SOURCE"] = path
      folder = Pathname(path).join("Series/Estación (2021)")
      folder.mkpath
      folder.join("S01E01.mp4").write("video")
      LibraryScan.new.call
      series = MediaCollection.in_source(MediaSource.new).find_by!(title: "Estación")
      series.update!(imdb_id: "tt1000001")
      episode = series.media_items.sole
      episode.update!(imdb_id: "tt1000002")
      observe("tt1000001", Date.new(2026, 12, 25), 8.1, 50)
      observe("tt1000001", Date.new(2026, 12, 29), 8.2, 75)
      observe("tt1000002", Date.new(2026, 12, 28), 9.5, 10)
      profile = Profile.create!(name: "Serie")
      post sign_in_path, params: { profile_id: profile.id }

      get media_collection_path(series), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".imdb-rating-history svg[role=img] polyline", count: 1
      assert_select ".imdb-rating-history tbody tr", count: 2
      assert_select ".film-score strong", text: "8,2/10"
      assert_select ".film-score strong", text: "9,5/10", count: 0
      get media_item_path(episode)
      assert_response :success
      assert_select ".imdb-rating-history", count: 0
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = original_source
  end

  private

  def observe(id, date, rating, votes)
    ImdbRatingObservation.create!(imdb_id: id, observed_on: date, observed_at: date.to_time.utc + 5.hours, rating: rating, votes: votes)
  end
end
