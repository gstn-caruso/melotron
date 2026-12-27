require "test_helper"

class ScreenTitleRatingTest < ActiveSupport::TestCase
  # Both connections must see committed titles and profiles.
  self.use_transactional_tests = false

  setup do
    @profile = Profile.create!(name: "Prueba de puntajes")
    @movie = MediaItem.create!(source_key: "rating-test", relative_path: "film.mp4", kind: "movie",
      category: "Películas", title: "Film", search_text: "film", byte_size: 100,
      file_modified_at: Time.current, scan_token: "scan")
    @series = MediaCollection.create!(source_key: "rating-test", relative_path: "series", kind: "series",
      category: "Series", title: "Series", search_text: "series", scan_token: "scan")
  end

  teardown do
    @profile&.destroy!
    @movie&.destroy!
    @series&.destroy!
  end

  test "concurrent ratings produce one valid rating per profile and title" do
    [@movie, @series].each do |title|
      ready = Queue.new
      start = Queue.new
      workers = [3.0, 4.5].map do |value|
        Thread.new do
          ready << true
          start.pop
          ActiveRecord::Base.connection_pool.with_connection do
            candidate = title.class.find(title.id)
            profile = Profile.find(@profile.id)
            candidate.rate_by(profile, value)
          end
        end
      end
      workers.size.times { ready.pop }
      workers.size.times { start << true }
      assert workers.all?(&:value)
      assert_includes [3.0, 4.5], title.media_ratings.sole.rating
      assert_equal @profile.id, title.media_ratings.sole.profile_id
    end
  end
end
