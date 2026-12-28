require "test_helper"
require "tmpdir"

class CatalogStatusTest < ActiveSupport::TestCase
  test "version comes from the image release file, never an invented tag" do
    Dir.mktmpdir do |directory|
      path = Pathname(directory).join("RELEASE_VERSION")
      assert_nil ReleaseVersion.read(path)
      path.write("unversioned\n")
      assert_nil ReleaseVersion.read(path)
      path.write("v0.18.32\n")
      assert_equal "v0.18.32", ReleaseVersion.read(path)
    end
  end

  test "tracks first incorporation per source even after updates removal and reappearance" do
    Dir.mktmpdir do |directory|
      source = MediaSource.new(location: directory)
      first = Pathname(directory).join("Películas/Primera (2020).mp4")
      first.dirname.mkpath
      first.write("video sintético")
      LibraryScan.new(source).call
      item = MediaItem.in_source(source).sole
      original = Time.utc(2026, 12, 24, 15, 45)
      item.update_columns(created_at: original)
      assert_equal original, CatalogStatus.new(source: source, version: "v0.18.32").last_added_at

      first.write("video sintético modificado")
      LibraryScan.new(source).call
      item.reload.update!(title: "Corrección de metadatos")
      assert_equal original, item.reload.created_at
      assert_equal original, CatalogStatus.new(source: source).last_added_at

      first.delete
      LibraryScan.new(source).call
      assert_not item.reload.available?
      assert_equal original, CatalogStatus.new(source: source).last_added_at
      first.write("video sintético")
      LibraryScan.new(source).call
      assert_equal item.id, MediaItem.in_source(source).sole.id
      assert_equal original, CatalogStatus.new(source: source).last_added_at

      second = Pathname(directory).join("Música/Suelta.mp3")
      second.dirname.mkpath
      second.write("audio sintético")
      LibraryScan.new(source).call
      latest = MediaItem.in_source(source).find_by!(relative_path: "Música/Suelta.mp3").created_at
      assert_operator latest, :>, original
      assert_equal latest, CatalogStatus.new(source: source).last_added_at
      Dir.mktmpdir do |other_directory|
        other = MediaSource.new(location: other_directory)
        Pathname(other_directory).join("Otra película.mp4").write("video sintético")
        LibraryScan.new(other).call
        MediaItem.in_source(other).sole.update_columns(created_at: latest + 1.day)
        assert_equal latest + 1.day, CatalogStatus.new(source: other).last_added_at
        assert_equal latest, CatalogStatus.new(source: source).last_added_at
      end
      assert_nil CatalogStatus.new(source: MediaSource.new(location: "/fuente-inexistente")).last_added_at
    end
  end
end
