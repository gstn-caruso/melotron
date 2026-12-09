require "test_helper"
require "tmpdir"

class LocalLibraryTest < ActionDispatch::IntegrationTest
  test "indexes one source and streams authenticated byte ranges with isolated activity" do
    with_library do |source, root|
      relative_path = "Música/Artista/Álbum/01 Canción.mp3"
      path = Pathname(root).join(relative_path)
      FileUtils.mkdir_p(path.dirname)
      File.binwrite(path, "0123456789")

      assert_equal 1, LibraryScan.new(source).call
      track = MediaItem.in_source(source).sole
      assert_equal ["Canción", "Artista", "Álbum"], [track.title, track.artist, track.media_collection.title]
      assert_equal 1, LibraryScan.new(source).call
      assert_equal track.id, MediaItem.in_source(source).sole.id

      get media_stream_path(track), headers: { "Range" => "bytes=2-5" }
      assert_redirected_to sign_in_path
      get history_path
      assert_redirected_to sign_in_path

      post sign_up_path, params: { profile: { name: "Julia", avatar: "fox", password: "verification-1234" } }
      assert_redirected_to catalog_home_path
      get media_stream_path(track), headers: { "Range" => "bytes=2-5" }
      assert_response :partial_content
      assert_equal "2345", response.body
      assert_equal "bytes 2-5/10", response.headers["Content-Range"]

      post favorite_media_path(track)
      post media_activity_path(track), params: { position: 0, duration: 100 }, as: :json
      get history_path
      assert_select ".history-list li", count: 0

      post media_activity_path(track), params: { position: 22, duration: 100 }, as: :json
      assert_response :no_content
      get history_path
      assert_select ".history-list a[href=?]", media_item_path(track, reproducir: 1), text: /Canción.*22 % reproducido/m
      get favorites_path
      assert_select ".media-card", text: /Canción/

      other = open_session
      other.post sign_up_path, params: { profile: { name: "Ramiro", avatar: "frog", password: "verification-5678" } }
      other.get favorites_path
      other.assert_select ".media-card", count: 0
      other.get history_path
      other.assert_select ".history-list li", count: 0
      assert_equal 22.0, Profile.find_by!(name: "Julia").media_activities.sole.position

      File.delete(path)
      assert_equal 0, LibraryScan.new(source).call
      assert_empty MediaItem.in_source(source)
      assert MediaActivity.exists?(media_item: track)
      get history_path
      assert_select ".history-list .track-link", text: /Canción.*No disponible/m
      assert_select ".history-list a", count: 0
    end
  end

  test "learns from Letterboxd watchlist and does not recommend already viewed titles" do
    with_library do |source, root|
      %w[Pendiente Terminada].each do |title|
        path = Pathname(root).join("Películas", "#{title} (2020)", "#{title}.mp4")
        FileUtils.mkdir_p(path.dirname)
        File.binwrite(path, title)
      end
      LibraryScan.new(source).call
      profile = Profile.create!(name: "Inés", password: "verification-1234",
        letterboxd_import: {
          "watchlist" => [{ "title" => "Pendiente", "year" => 2020 }, { "title" => "Terminada", "year" => 2020 }],
          "watched" => [{ "title" => "Terminada", "year" => 2020 }]
        })
      assert_equal ["Pendiente"], Recommendations.new(profile, MediaItem.in_source(source)).picks.map(&:title)

      post sign_in_path, params: { name: profile.name, password: "verification-1234" }
      get catalog_home_path
      assert_select '[aria-labelledby="picks-title"] .media-card', text: /Pendiente/

      other = open_session
      other.post sign_up_path, params: { profile: { name: "Cecilia", avatar: "planet", password: "verification-5678" } }
      other.get catalog_home_path
      other.assert_select "#picks-title", count: 0
    end
  end

  private

  def with_library
    Dir.mktmpdir("melotron-library") do |root|
      original = ENV["MELOTRON_MEDIA_SOURCE"]
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      yield MediaSource.new, root
    ensure
      ENV["MELOTRON_MEDIA_SOURCE"] = original
    end
  end
end
