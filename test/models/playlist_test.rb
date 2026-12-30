require "test_helper"

class PlaylistTest < ActiveSupport::TestCase
  test "ordered playlist uses media items, preserves duplicate occurrences and existing audio-only policy" do
    profile = Profile.create!(name: "Synthetic")
    playlist = profile.playlists.create!(title: "Sequence", source_key: "synthetic")
    first = item("First", "track")
    second = item("Second", "track")
    video = item("Video", "movie")
    other = item("Other source", "track", source_key: "other")
    playlist.append_items([first, second, first])
    assert_equal [first, second, first], playlist.entries.map(&:media_item)
    last = playlist.entries.last
    playlist.move_entry(last.id, -1)
    assert_equal [first, first, second], playlist.reload.entries.map(&:media_item)
    assert_raises(ActiveRecord::RecordInvalid) { playlist.append_items([first, video]) }
    assert_raises(ActiveRecord::RecordInvalid) { playlist.append_items([other]) }
    assert_equal [first, first, second], playlist.reload.entries.map(&:media_item)
    assert_equal playlist.id, MusicPlaylist.find(playlist.id).id
    assert_equal playlist.id, profile.music_playlists.sole.id
    assert_equal playlist.id, GlobalID::Locator.locate("gid://#{GlobalID.app}/MusicPlaylist/#{playlist.id}").id
    assert_equal "music_playlist", Playlist.model_name.param_key
    assert_equal "music_playlists", Playlist.table_name
  end

  private

  def item(name, kind, source_key: "synthetic")
    MediaItem.create!(source_key: source_key, relative_path: "#{name}.mkv", kind: kind, category: kind,
      title: name, search_text: name, byte_size: 1, file_modified_at: Time.current, scan_token: "test")
  end
end
