require "test_helper"
require "tmpdir"

class LibrarySnapshotTest < ActiveSupport::TestCase
  test "indexes mixed files, multi-disc albums, episodes and extras with stable collection identities" do
    Dir.mktmpdir do |root|
      root = Pathname(root)
      source = MediaSource.new(location: root.to_s)
      files = {
        "Cine/Faro (2020).mkv" => "film",
        "Series/Órbita/Temporada 1/S01E02 La señal.mkv" => "episode",
        "Series/Órbita/Extras/Entrevista.mkv" => "extra",
        "Música/Artista/Álbum (2021)/CD1/01 Primer tema.flac" => "audio",
        "Música/Artista/Álbum (2021)/CD2/01 Segundo tema.flac" => "audio",
        "Música/Artista/Álbum (2021)/album.nfo" => "<album><title>Álbum</title><artist>Artista NFO</artist></album>",
        "Música/Tema suelto.mp3" => "audio",
        "Cine/Faro (2020).es.srt" => "subtitles",
        "Cine/poster.jpg" => "image",
        ".oculto.mkv" => "hidden"
      }
      files.each do |name, contents|
        file = root.join(name)
        file.dirname.mkpath
        file.write(contents)
      end
      root.join("enlace.mkv").make_symlink(root.join("Cine/Faro (2020).mkv"))
      root.join("Vacía").mkpath

      assert_equal 6, LibraryScan.new(source).call
      entries = MediaItem.in_source(source).index_by(&:relative_path)
      film = entries.fetch("Cine/Faro (2020).mkv")
      assert_equal ["movie", "Faro", 2020], [film.kind, film.title, film.year]
      assert_equal ["Cine/Faro (2020).es.srt"], film.subtitles
      assert_equal "Cine/poster.jpg", film.artwork_path
      episode = entries.fetch("Series/Órbita/Temporada 1/S01E02 La señal.mkv")
      assert_equal ["episode", "La señal", 1, 2], [episode.kind, episode.title, episode.season, episode.episode]
      assert_equal "Órbita", episode.media_collection.title
      assert_equal "video", entries.fetch("Series/Órbita/Extras/Entrevista.mkv").kind
      assert_nil entries.fetch("Series/Órbita/Extras/Entrevista.mkv").media_collection_id

      first = entries.fetch("Música/Artista/Álbum (2021)/CD1/01 Primer tema.flac")
      second = entries.fetch("Música/Artista/Álbum (2021)/CD2/01 Segundo tema.flac")
      album = first.media_collection
      assert_equal ["Álbum", "Artista NFO", 2021], [album.title, album.artist, album.year]
      assert_equal [album.id, album.id], [first.media_collection_id, second.media_collection_id]
      assert_equal [1, 1, 2, 1], [first.disc, first.track, second.disc, second.track]
      assert_nil entries.fetch("Música/Tema suelto.mp3").media_collection_id
      assert_equal %w[Cine Música Series Vacía].sort, LibraryIndex.folders_for(source).sort

      root.join(second.relative_path).unlink
      assert_equal 5, LibraryScan.new(source).call
      assert album.reload.available?
      assert_not second.reload.available?
      assert first.reload.available?
      assert_equal album.id, first.media_collection_id
    end
  end
end
