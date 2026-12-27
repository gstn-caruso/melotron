require "test_helper"
require "tmpdir"

class LibraryReindexTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  test "reindexes from the library page when the source is reachable" do
    Dir.mktmpdir do |root|
      original_source = ENV["MELOTRON_MEDIA_SOURCE"]
      ENV["MELOTRON_MEDIA_SOURCE"] = root
      source = MediaSource.new
      Pathname(root).join("Faro.mkv").write("video")
      profile = Profile.create!(name: "Julia")
      post sign_in_path, params: { profile_id: profile.id }

      get library_path, headers: { "Accept-Language" => "es" }
      assert_select "form[action=?][data-long-submit='Reindexando…'] button:not([disabled])",
        scan_library_path, text: "Reindexar catálogo"

      assert_enqueued_jobs 1, only: LibraryRefreshJob do
        post scan_library_path, headers: { "Accept-Language" => "es" }
      end
      assert_empty MediaItem.in_source(source)
      follow_redirect! headers: { "Accept-Language" => "es" }
      assert_select "#library-refresh-status", text: "Actualización pendiente."
      assert_select "button[disabled]", text: "Reindexar catálogo"
      assert_no_enqueued_jobs do
        post scan_library_path, headers: { "Accept-Language" => "es" }
      end
      run = LibraryRefreshRun.where(source_key: source.key).sole
      assert_equal "queued", run.status
      assert_enqueued_with(job: LibraryRefreshJob, args: [run.id])

      # Exercise the same job without invoking external metadata providers.
      run.update!(enrich: false)
      perform_enqueued_jobs(only: LibraryRefreshJob)
      get library_path, headers: { "Accept-Language" => "es" }
      assert_select "#library-refresh-status", text: "1 archivo indexado."
      assert_equal "Faro", MediaItem.in_source(source).sole.title

      ENV["MELOTRON_MEDIA_SOURCE"] = File.join(root, "unavailable")
      get library_path, headers: { "Accept-Language" => "es" }
      assert_select "#library-source-status.is-error"
      assert_select "button[disabled][aria-describedby='library-source-status']", text: "Reindexar catálogo"
    ensure
      ENV["MELOTRON_MEDIA_SOURCE"] = original_source
    end
  end

  test "an interrupted reindex keeps the catalog from the last successful scan" do
    Dir.mktmpdir do |root|
      source = MediaSource.new(location: root)
      album = Pathname(root).join("Música/Artista/Álbum")
      album.mkpath
      album.join("01 Tema.flac").write("audio")
      assert_equal 1, LibraryScan.new(source).call
      track = MediaItem.in_source(source).sole
      collection = track.media_collection
      album.join("album.nfo").write("<album><title>Título nuevo</title></album>")
      album.join("02 Otro tema.flac").write("audio")
      album.join("02 Otro tema.nfo").write("<track><title>Otro tema</title></track>")

      # A real read failure at the NFO boundary after the first track has been interpreted.
      reader = NfoMetadataReader.new
      interrupt_once = true
      reader.define_singleton_method(:read) do |path|
        if File.basename(path) == "02 Otro tema.nfo" && interrupt_once
          interrupt_once = false
          raise Errno::EIO
        end
        super(path)
      end
      interrupted_scan = LibraryScan.new(source, metadata_reader: reader)

      assert_raises(MediaSource::Unavailable) { interrupted_scan.call }
      assert_equal "Álbum", collection.reload.title
      assert_equal track.id, MediaItem.in_source(source).sole.id

      assert_equal 2, interrupted_scan.call
      assert_equal "Título nuevo", collection.reload.title
      assert_equal track.id, MediaItem.in_source(source).find_by!(track: 1).id
    end
  end

  test "stores embedded metadata across reindexes and refreshes replaced files" do
    Dir.mktmpdir do |root|
      source = MediaSource.new(location: root)
      video = Pathname(root).join("Faro.mkv")
      subtitles = Pathname(root).join(".subtitles.srt")
      subtitles.write("1\n00:00:00,000 --> 00:00:01,000\nHola\n")
      assert system("ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "color=s=32x32:d=1",
        "-i", subtitles.to_s, "-c:v", "libvpx", "-threads", "1", "-c:s", "srt",
        "-metadata:s:s:0", "title=Castellano", video.to_s)

      assert_equal 1, LibraryScan.new(source).call
      item = MediaItem.in_source(source).sole
      probe = MediaProbe.new(source)
      assert_nil item.file_metadata
      assert_equal 1, probe.refresh
      saved = item.reload.file_metadata
      assert_in_delta 1.0, saved.data.dig("format", "duration").to_f
      assert_equal "vp8", saved.data.fetch("streams").first.fetch("codec_name")
      assert_equal 1, LibraryScan.new(source).call
      assert_equal 0, probe.refresh

      displaced = video.sub_ext(".backup")
      video.rename(displaced)
      assert_equal [["stream-1", "Castellano"]], MediaFiles.new(item.reload, source).subtitle_tracks
      assert_equal 0, LibraryScan.new(source).call
      assert_equal saved.id, item.reload.file_metadata.id
      displaced.rename(video)
      assert_equal 1, LibraryScan.new(source).call
      assert_equal 0, probe.refresh

      assert system("ffmpeg", "-y", "-loglevel", "error", "-f", "lavfi", "-i", "color=s=48x48:d=2",
        "-c:v", "libvpx", "-threads", "1", video.to_s)
      assert_equal 1, LibraryScan.new(source).call
      assert_equal 1, probe.refresh
      assert_in_delta 2.0, item.reload.file_metadata.data.dig("format", "duration").to_f
      assert_empty MediaFiles.new(item, source).subtitle_tracks
    end
  end

  private

  def queue_adapter_for_test
    ActiveJob::QueueAdapters::TestAdapter.new
  end
end
