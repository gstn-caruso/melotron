require "test_helper"
require "tmpdir"

class NfoScanTest < ActiveSupport::TestCase
  test "file-specific metadata takes precedence over movie sidecar" do
    Dir.mktmpdir do |root|
      source = MediaSource.new(location: root)
      folder = Pathname(root).join("Cine")
      folder.mkpath
      folder.join("Faro.mkv").write("video")
      folder.join("Faro.nfo").write("<movie><title>Título específico</title><genre>Drama</genre></movie>")
      folder.join("movie.nfo").write("<movie><title>Otro título</title><genre>Acción</genre></movie>")

      LibraryScan.new(source).call
      item = MediaItem.in_source(source).sole
      assert_equal "Título específico", item.title
      assert_equal ["Drama"], item.genres
      folder.join("Faro.nfo").unlink
      LibraryScan.new(source).call
      assert_equal "Otro título", item.reload.title
      assert_equal ["Acción"], item.genres
    end
  end
end
