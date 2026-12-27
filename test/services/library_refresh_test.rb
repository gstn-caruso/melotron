require "test_helper"
require "tmpdir"

class LibraryRefreshTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  FakeProbe = Data.define(:calls) do
    def refresh
      calls << :probe
      2
    end
  end

  FakePosters = Data.define(:calls) do
    def import
      calls << :posters
      3
    end
  end

  FakeMetadata = Data.define(:calls) do
    def refresh(kind)
      calls << kind
      { updated: 4, errors: [] }
    end
  end

  test "inventory alone saves index without enrichment" do
    with_library do |source, calls, refresh|
      run = LibraryRefreshRun.request!(source, enrich: false)
      run.perform(source, refresh: refresh)
      assert run.completed?
      assert_equal({ "indexed" => 1 }, run.result)
      assert_equal "Faro", MediaItem.in_source(source).sole.title
      assert_empty calls
    end
  end

  test "complete update saves both inventory and enrichment and skips a repeated execution" do
    with_library do |source, calls, refresh|
      run = LibraryRefreshRun.request!(source)
      run.perform(source, refresh: refresh)
      assert run.completed?
      assert_equal "Faro", MediaItem.in_source(source).sole.title
      assert_equal 1, run.result.fetch("indexed")
      assert_equal 2, run.result.fetch("probed")
      assert_equal 3, run.result.fetch("posters")
      assert_equal({ "updated" => 4, "errors" => [] }, run.result.fetch("metadata").fetch("music"))
      assert_equal [:probe, "music", :posters, "films", "series"], calls

      run.perform(source, refresh: refresh)
      assert_equal [:probe, "music", :posters, "films", "series"], calls
    end
  end

  test "unavailable source stops all dependent stages and releases reservation" do
    with_library do |source, calls, _refresh|
      missing = MediaSource.new(location: File.join(source.root, "missing"))
      run = LibraryRefreshRun.request!(missing)
      refresh = LibraryRefresh.new(missing, probe: FakeProbe.new(calls), posters: FakePosters.new(calls),
        metadata: FakeMetadata.new(calls))
      assert_no_enqueued_jobs { run.perform(missing, refresh: refresh) }
      assert run.failed?
      assert run.error_message.present?
      assert_empty calls
      assert LibraryRefreshRun.request!(missing).queued?
    end
  end

  test "a queued or running update prevents a second reservation" do
    with_library do |source, _calls, _refresh|
      run = LibraryRefreshRun.request!(source)
      assert_raises(LibraryScan::Busy) { LibraryRefreshRun.request!(source) }
      run.running!
      File.open(Rails.root.join("storage", "library-refresh-#{source.key}.lock"), "w") do |lock|
        lock.flock(File::LOCK_EX)
        assert_raises(LibraryScan::Busy) { LibraryRefreshRun.request!(source) }
      end
      run.completed!
      assert LibraryRefreshRun.request!(source).queued?
    end
  end

  test "interrupted running or abandoned unqueued requests can be retried" do
    with_library do |source, _calls, _refresh|
      run = LibraryRefreshRun.request!(source)
      run.running!
      next_run = LibraryRefreshRun.request!(source)
      assert run.reload.failed?
      next_run.update!(updated_at: 2.minutes.ago)
      assert LibraryRefreshRun.request!(source).queued?
      assert next_run.reload.failed?
    end
  end

  private

  def with_library
    Dir.mktmpdir do |root|
      Pathname(root).join("Faro.mkv").write("video")
      source = MediaSource.new(location: root)
      calls = []
      refresh = LibraryRefresh.new(source, probe: FakeProbe.new(calls), posters: FakePosters.new(calls),
        metadata: FakeMetadata.new(calls))
      yield source, calls, refresh
    end
  end
end
