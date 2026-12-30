require "test_helper"
require "tmpdir"

class IncrementalLibraryScanTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "only a stable observed file becomes a catalogue work and missing source entries are preserved" do
    Dir.mktmpdir do |root|
      source = MediaSource.new(location: root)
      file = Pathname(root).join("Films/Nueva (2026).mkv")
      file.dirname.mkpath
      file.write("initial")
      changes = StableLibraryChanges.new(source.key, state_path: Rails.root.join("tmp", "observations-#{source.key}.json"))

      travel_to(Time.utc(2026, 12, 30, 5)) do
        assert_equal 0, LibraryScan.new(source).call(changes: changes)
        assert_empty MediaItem.in_source(source)
        travel 3.minutes
        file.write("copy still growing")
        assert_equal 0, LibraryScan.new(source).call(changes: changes)
        travel 3.minutes
        assert_equal 1, LibraryScan.new(source).call(changes: changes)
        item = MediaItem.in_source(source).sole
        assert_equal file.size, item.byte_size
        assert_equal "Nueva", item.title
        old_updated_at = item.updated_at
        travel 3.minutes
        assert_equal 0, LibraryScan.new(source).call(changes: changes)
        assert_equal old_updated_at, item.reload.updated_at
        file.delete
        travel 3.minutes
        assert_equal 0, LibraryScan.new(source).call(changes: changes)
        assert item.reload.available?
      end
    ensure
      FileUtils.rm_f(Rails.root.join("tmp", "observations-#{source&.key}.json"))
    end
  end
  test "batch limit continues durable observations without importing temporary or zero byte files" do
    Dir.mktmpdir do |root|
      source = MediaSource.new(location: root)
      path = Pathname(root)
      3.times { |i| path.join("Film-#{i}.mp4").write("video") }
      %w[.hidden.mp4 unfinished.part.mp4 unfinished.partial.mp4 unfinished.tmp.mp4 movie.mkv.part].each do |name|
        path.join(name).write("copy")
      end
      path.join("empty.mp4").write("")
      path.join("tmp").mkdir
      path.join("tmp/not-ready.mp4").write("copy")
      state = Rails.root.join("tmp", "observations-#{source.key}.json")
      scan = -> { LibraryScan.new(source).call(changes: StableLibraryChanges.new(source.key, state_path: state, limit: 2)) }
      travel_to(Time.utc(2026, 12, 30, 5)) do
        assert_equal 0, scan.call
        travel 3.minutes
        assert_equal 2, scan.call
        travel 3.minutes
        assert_equal 1, scan.call
        assert_equal %w[Film-0.mp4 Film-1.mp4 Film-2.mp4], MediaItem.in_source(source).order(:relative_path).pluck(:relative_path)
      end
    ensure
      FileUtils.rm_f(state)
    end
  end

  test "changed existing file keeps id and manual metadata while old technical cache becomes stale" do
    Dir.mktmpdir do |root|
      source = MediaSource.new(location: root)
      path = Pathname(root).join("Film.mp4")
      path.write("video")
      LibraryScan.new(source).call
      item = MediaItem.in_source(source).sole
      item.update!(manual_metadata: { "title" => "Título elegido" })
      old = item.create_file_metadata!(**MediaFileRevision.of(item).to_h, data: { "format" => { "duration" => "10" } })
      state = Rails.root.join("tmp", "observations-#{source.key}.json")
      scan = -> { LibraryScan.new(source).call(changes: StableLibraryChanges.new(source.key, state_path: state)) }
      path.write("longer video")
      travel_to(Time.utc(2026, 12, 30, 5)) do
        assert_equal 0, scan.call
        assert old.current_for?(item.reload)
        travel 3.minutes
        assert_equal 1, scan.call
        assert_equal item.id, MediaItem.in_source(source).sole.id
        assert_equal "Título elegido", item.reload.display_title
        refute old.current_for?(item)
      end
    ensure
      FileUtils.rm_f(state)
    end
  end

  test "a parent swapped to a symlink after observation cannot publish outside media" do
    Dir.mktmpdir do |root|
      Dir.mktmpdir do |outside|
        source = MediaSource.new(location: root)
        folder = Pathname(root).join("Films")
        folder.mkpath
        file = folder.join("Film.mp4")
        file.write("video")
        replacement = Pathname(outside).join("Film.mp4")
        replacement.write("video")
        File.utime(file.atime, file.mtime, replacement)
        Pathname(outside).join("Film.nfo").write("<movie><title>Externo</title></movie>")
        state = Rails.root.join("tmp", "observations-#{source.key}.json")
        changes = StableLibraryChanges.new(source.key, state_path: state)

        travel_to(Time.utc(2026, 12, 30, 5)) do
          assert_equal 0, LibraryScan.new(source).call(changes: changes)
          travel 3.minutes
          original = changes.method(:files)
          changes.define_singleton_method(:files) do |tree|
            candidates = original.call(tree)
            File.rename(folder, Pathname(root).join("former"))
            File.symlink(outside, folder)
            candidates
          end
          assert_equal 0, LibraryScan.new(source).call(changes: changes)
          assert_empty MediaItem.in_source(source)
        end
      ensure
        FileUtils.rm_f(state)
      end
    end
  end

  test "direct symlink sidecars outside source are ignored" do
    Dir.mktmpdir do |root|
      Dir.mktmpdir do |outside|
        source = MediaSource.new(location: root)
        path = Pathname(root)
        path.join("Film.mp4").write("video")
        Pathname(outside).join("Film.nfo").write("<movie><title>Externo</title></movie>")
        Pathname(outside).join("poster.jpg").write("image")
        Pathname(outside).join("Film.srt").write("subtitles")
        %w[Film.nfo poster.jpg Film.srt].each { |name| File.symlink(File.join(outside, name), path.join(name)) }
        state = Rails.root.join("tmp", "observations-#{source.key}.json")
        changes = StableLibraryChanges.new(source.key, state_path: state)
        travel_to(Time.utc(2026, 12, 30, 5)) do
          assert_equal 0, LibraryScan.new(source).call(changes: changes)
          travel 3.minutes
          assert_equal 1, LibraryScan.new(source).call(changes: changes)
          item = MediaItem.in_source(source).sole
          assert_equal "Film", item.title
          assert_nil item.artwork_path
          assert_empty item.subtitles
        end
      ensure
        FileUtils.rm_f(state)
      end
    end
  end

end
