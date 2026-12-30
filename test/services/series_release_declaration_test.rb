require "test_helper"
require "tmpdir"

class SeriesReleaseDeclarationTest < ActiveSupport::TestCase
  test "an explicitly confirmed release keeps episode IDs, playback and membership on reimport" do
    with_library do |root|
      parent, saga, episodes = index_catalog(root)
      activity = Profile.create!(name: "Synthetic profile").media_activities.create!(
        media_item: episodes.first, position: 45, duration: 120, played_at: Time.current)
      old_ids = episodes.map(&:id)
      release = nil

      assert_difference -> { MediaCollection.count }, 1 do
        release = declaration(parent, saga, episodes).call
      end
      assert_equal "series", release.kind
      assert_equal "oad", release.distribution
      assert_equal "Verified archive", release.display_title
      assert_equal 2021, release.display_year
      assert_equal "A verified synthetic description", release.display_synopsis.fetch("text")
      assert_equal old_ids.sort, release.available_items.ids.sort
      assert_equal old_ids.first, activity.reload.media_item_id
      assert_equal 45, activity.position
      assert_equal "series", saga.members.find_by!(media_collection: release).role
      assert_equal old_ids.sort, saga.members.where(role: "ova").pluck(:media_item_id).sort
      assert_equal 1, parent.available_items.count

      cards = SeriesEpisodes.new(release, entries: release.available_items.to_a, progress: {},
        ratings: ImdbEpisodeRatings.new(release, release.available_items.to_a), requested: "")
      assert_equal 2, cards.total
      assert_equal [SeriesEpisodes::UNKNOWN], cards.sections.keys
      assert_equal 2, cards.rows.size

      assert_no_difference -> { MediaCollection.count } do
        assert_equal release.id, declaration(parent, saga, episodes).call.id
      end
      assert_equal 1, saga.members.where(media_collection_id: release.id).count
      LibraryScan.new.call
      assert_equal old_ids.sort, release.reload.available_items.ids.sort
      assert_equal "oad", release.distribution
      assert_equal "Verified archive", release.display_title
      assert_equal 2021, release.display_year
      assert_equal 1, parent.reload.available_items.count
      assert_equal 45, activity.reload.position
      assert_equal old_ids.sort, saga.members.where(role: "ova").pluck(:media_item_id).sort

      # A later file is not part of the verified release just because it was
      # placed in the same directory. Only explicitly confirmed members persist.
      Pathname(root).join("Anime/Fiction/OAD/Unconfirmed.mkv").write("fixture")
      LibraryScan.new.call
      assert_equal old_ids.sort, release.reload.available_items.ids.sort
      unknown = MediaItem.in_source(MediaSource.new).find_by!(relative_path: "Anime/Fiction/OAD/Unconfirmed.mkv")
      assert_equal parent.id, unknown.media_collection_id
      assert_equal release.id, declaration(parent, saga, episodes).call.id
      assert_raises(SeriesReleaseDeclaration::Invalid) { declaration(parent, saga, episodes + [unknown]).call }
      assert_equal 45, activity.reload.position
    end
  end

  test "invalid or partial declarations do not move any episode or create a collection" do
    with_library do |root|
      parent, saga, episodes = index_catalog(root)
      assert_no_difference -> { MediaCollection.count } do
        [episodes.take(1), episodes + [parent.available_items.find_by!(relative_path: "Anime/Fiction/S01E01.mkv")]].each do |subset|
          assert_raises(SeriesReleaseDeclaration::Invalid) { declaration(parent, saga, subset).call }
        end
        assert_raises(SeriesReleaseDeclaration::Invalid) do
          declaration(parent, saga, episodes, source_url: "javascript:alert(1)").call
        end
        saga.members.find_by!(media_item: episodes.first).update!(decision: "excluded")
        assert_raises(SeriesReleaseDeclaration::Invalid) { declaration(parent, saga, episodes).call }
      end
      assert_equal parent.id, episodes.first.reload.media_collection_id
      assert_equal parent.id, episodes.second.reload.media_collection_id
    end
  end

  test "a scan that already captured its grouping cannot overwrite a concurrent release declaration" do
    with_library do |root|
      parent, saga, episodes = index_catalog(root)
      candidate = declaration(parent, saga, episodes)
      source = MediaSource.new
      index_publisher = LibraryIndexPublisher.new(source.key)
      test = self
      publisher = Object.new
      publisher.define_singleton_method(:publish) do |snapshot|
        # This is exactly the interval between reading the declarations and
        # persisting the scan snapshot, while the real scan owns its file lock.
        test.assert_raises(LibraryScan::Busy) { candidate.call }
        index_publisher.publish(snapshot)
      end

      assert_no_difference -> { MediaCollection.count } do
        LibraryScan.new(source, publisher: publisher).call
      end
      assert_equal parent.id, episodes.first.reload.media_collection_id
      release = candidate.call
      assert_equal episodes.map(&:id).sort, release.available_items.ids.sort
      LibraryScan.new(source).call
      assert_equal episodes.map(&:id).sort, release.reload.available_items.ids.sort
      assert release.available?
    end
  end

  private

  def declaration(parent, saga, episodes, source_url: "https://example.invalid/official-archive")
    SeriesReleaseDeclaration.new(parent: parent, saga: saga, root_path: "Anime/Fiction/OAD",
      item_ids: episodes.map(&:id), distribution: "oad", title: "Verified archive", source_url: source_url,
      year: 2021, synopsis: "A verified synthetic description")
  end

  def index_catalog(root)
    %w[Anime/Fiction/S01E01.mkv Anime/Fiction/OAD/Archive-01.mkv Anime/Fiction/OAD/Archive-02.mkv].each do |relative|
      path = Pathname(root).join(relative)
      path.dirname.mkpath
      path.write("fixture")
    end
    LibraryScan.new.call
    parent = MediaCollection.in_source(MediaSource.new).find_by!(relative_path: "Anime/Fiction")
    episodes = parent.available_items.where("relative_path LIKE ?", "Anime/Fiction/OAD/%").to_a
    saga = CatalogSaga.find_or_create_by!(source_key: parent.source_key, root_path: parent.relative_path) { |s| s.title = parent.title }
    saga.members.find_or_create_by!(media_collection: parent) { |m| m.role = "series"; m.evidence = "manual"; m.decision = "included" }
    episodes.each do |episode|
      saga.members.find_or_create_by!(media_item: episode) { |m| m.role = "ova"; m.evidence = "explicit_ova_folder" }
    end
    [parent, saga, episodes]
  end

  def with_library
    previous = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir("series-release") do |root|
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      yield root
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = previous
  end
end
