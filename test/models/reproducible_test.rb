require "test_helper"
require "tmpdir"

class ReproducibleTest < ActiveSupport::TestCase
  test "movie episode track and video are concrete reproducibles over stable indexed records" do
    series = Series.create!(group_attributes("series", "Show"))
    album = Album.create!(group_attributes("album", "Record"))
    movie = MediaItem.create!(item_attributes("movie", "Movie"))
    episode = MediaItem.create!(item_attributes("episode", "Episode").merge(media_collection: series))
    track = MediaItem.create!(item_attributes("track", "Track").merge(media_collection: album))
    video = MediaItem.create!(item_attributes("video", "Video"))
    [movie, episode, track, video].zip([Movie, Episode, Track, Video]).each do |item, type|
      assert_instance_of type, MediaItem.find(item.id)
      assert_kind_of Reproducible, item
      assert_equal item.id, GlobalID::Locator.locate("gid://#{GlobalID.app}/MediaItem/#{item.id}").id
    end
    assert_equal [false, false, true, false], [movie, episode, track, video].map(&:audio?)
    assert_equal [true, true, false, true], [movie, episode, track, video].map(&:video_preferences_supported?)
    assert_equal [true, true, false, false], [movie, episode, track, video].map(&:screen_feedback_supported?)
    assert movie.movie_slug.present?
    assert_nil track.movie_slug
    assert_equal series, episode.series_or_self
    assert_equal album, track.album
    assert_equal movie, movie.series_or_self
    assert_raises(ActiveRecord::RecordNotFound) { Movie.find(track.id) }
    assert_equal "media_item", Movie.model_name.param_key
    assert_equal "item:#{movie.id}", CatalogWorkDesignInput.reference(movie)
  end

  test "physical media file binds source path MIME and revision while the playable work retains identity" do
    Dir.mktmpdir("synthetic-source") do |root|
      Dir.mktmpdir("other-source") do |other|
        source = MediaSource.new(location: root)
        path = File.join(root, "silence.wav")
        File.binwrite(path, "synthetic bytes")
        File.binwrite(File.join(other, "silence.wav"), "other")
        stat = File.stat(path)
        item = Track.create!(item_attributes("track", "Silence").merge(source_key: source.key,
          relative_path: "silence.wav", byte_size: stat.size, file_modified_at: stat.mtime.floor(6)))
        file = item.media_file
        assert_instance_of MediaFile, file
        assert_equal ".wav", file.extension
        assert_equal ".wav", MediaItem.select(:relative_path).find(item.id).extension
        assert_equal "audio/wav", file.stream_type
        assert_equal path, file.path_in(source)
        assert file.current_at?(path)
        assert_raises(MediaSource::Unavailable) { file.path_in(MediaSource.new(location: other)) }
        assert_equal path, MediaFiles.new(item, source).original
        assert_equal file.stream_type, MediaFiles.new(item, source).stream_type
        File.binwrite(path, "changed size")
        refute file.current_at?(path)
        assert_equal item.id, Track.find(item.id).id
      end
    end
  end

  private

  def group_attributes(kind, name)
    { kind: kind, title: name, search_text: name, category: kind, source_key: "synthetic", relative_path: name, scan_token: "test" }
  end

  def item_attributes(kind, name)
    group_attributes(kind, name).merge(relative_path: "#{name}.mkv", byte_size: 1, file_modified_at: Time.current)
  end
end
