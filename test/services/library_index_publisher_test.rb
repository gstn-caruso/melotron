require "test_helper"
require "tmpdir"

class LibraryIndexPublisherTest < ActiveSupport::TestCase
  SnapshotRecorder = Data.define(:snapshots) do
    def publish(snapshot)
      snapshots << snapshot
      snapshot.entries.size
    end
  end

  test "scan passes a completed snapshot without persistence details to its publisher" do
    Dir.mktmpdir do |root|
      source = MediaSource.new(location: root)
      album = Pathname(root).join("Música/Artista/Álbum")
      album.mkpath
      album.join("01 Tema.flac").write("audio")
      recorder = SnapshotRecorder.new([])

      assert_equal 1, LibraryScan.new(source, publisher: recorder).call
      snapshot = recorder.snapshots.sole
      entry = snapshot.entries.sole
      assert_equal ["Música"], snapshot.folders
      assert_equal "Música/Artista/Álbum", entry.collection_path
      assert_equal "Tema", entry.attributes.fetch(:title)
      assert_equal entry.collection_path, snapshot.collections.sole.fetch(:relative_path)
      assert_not entry.attributes.key?(:media_collection_id)
      assert_not entry.attributes.key?(:scan_token)
      assert_not entry.attributes.key?(:source_key)
      assert_empty MediaItem.in_source(source)
      assert_empty MediaCollection.in_source(source)
    end
  end

  test "a failed publication rolls back collection changes and retains the prior index" do
    Dir.mktmpdir do |root|
      source = MediaSource.new(location: root)
      album = Pathname(root).join("Música/Artista/Álbum")
      album.mkpath
      album.join("01 Tema.flac").write("audio")
      assert_equal 1, LibraryScan.new(source).call
      prior_item = MediaItem.in_source(source).sole
      prior_album = prior_item.media_collection
      prior_token = LibraryIndex.find_by!(source_key: source.key).scan_token

      recorder = SnapshotRecorder.new([])
      LibraryScan.new(source, publisher: recorder).call
      snapshot = recorder.snapshots.sole
      changed_collections = snapshot.collections.map { |attributes| attributes.merge(title: "Cambio no confirmado") }
      invalid_entry = LibrarySnapshot::Entry.new(collection_path: "no-existe", attributes: snapshot.entries.sole.attributes)
      corrupted = LibrarySnapshot.new(folders: snapshot.folders, collections: changed_collections, entries: [invalid_entry])

      assert_raises(KeyError) { LibraryIndexPublisher.new(source.key).publish(corrupted) }
      assert_equal "Álbum", prior_album.reload.title
      assert_equal prior_item.id, MediaItem.in_source(source).sole.id
      assert_equal prior_token, LibraryIndex.find_by!(source_key: source.key).scan_token
    end
  end
end
