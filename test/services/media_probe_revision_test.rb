require "test_helper"
require "tmpdir"

class MediaProbeRevisionTest < ActiveSupport::TestCase
  class Probe < MediaProbe
    attr_reader :paths

    def initialize(source, data:, &during_probe)
      super(source)
      @data = data
      @during_probe = during_probe
      @paths = []
    end

    private

    def probe(path)
      @paths << path
      @during_probe&.call(path)
      @data
    end
  end

  setup do
    @root = Pathname(Dir.mktmpdir)
    @source = MediaSource.new(location: @root.to_s)
  end

  teardown do
    FileUtils.remove_entry(@root) if @root
  end

  test "only current metadata contributes embedded tags, and refresh selects exactly the remaining revisions" do
    paths = %w[Current Size Time Empty Unavailable].to_h do |name|
      path = @root.join("#{name}.flac")
      path.binwrite("bytes")
      [name, path]
    end
    LibraryScan.new(@source).call
    items = MediaItem.in_source(@source).index_by(&:title)
    %w[Current Size Time Unavailable].each { |name| save_metadata(items.fetch(name), "Old") }
    items.fetch("Size").file_metadata.update!(byte_size: paths.fetch("Size").size + 1)
    item = items.fetch("Time")
    item.file_metadata.update!(file_modified_at: item.file_modified_at - 0.000001)
    items.fetch("Unavailable").update!(available: false)
    foreign = items.fetch("Current").dup
    foreign.update!(source_key: "other-source")
    save_metadata(foreign, "Foreign")

    scope = MediaItem.in_source(@source).where(kind: "track")
    embedded = EmbeddedAudioMetadata.new(scope)
    assert_equal ["Old"], embedded.for(items.fetch("Current")).fetch("genres")
    %w[Size Time Empty Unavailable].each { |name| assert_empty embedded.for(items.fetch(name)) }
    assert_empty embedded.for(foreign)

    probe = Probe.new(@source, data: metadata("New"))
    assert_nil probe.read(foreign)
    assert_equal 3, probe.refresh
    assert_equal %w[Empty.flac Size.flac Time.flac], probe.paths.map { |path| File.basename(path) }.sort
    assert_equal 0, probe.refresh
    embedded = EmbeddedAudioMetadata.new(scope)
    %w[Size Time Empty].each { |name| assert_equal ["New"], embedded.for(items.fetch(name)).fetch("genres") }
    assert_equal ["Old"], embedded.for(items.fetch("Current")).fetch("genres")
  end

  test "filesystem timestamps match the catalog at its persisted microsecond precision" do
    path = @root.join("Precision.flac")
    path.binwrite("bytes")
    timestamp = Time.at(1_700_000_000, 123_456_789, :nanosecond)
    File.utime(timestamp, timestamp, path)
    LibraryScan.new(@source).call
    item = MediaItem.in_source(@source).sole
    assert_equal File.stat(path).mtime.floor(6), item.file_modified_at

    probe = Probe.new(@source, data: metadata("New"))
    assert_equal metadata("New"), probe.read(item)
    assert_equal 0, probe.refresh
    assert_equal metadata("New"), item.reload.file_metadata.data
  end

  test "a file changed while its metadata is being read is not persisted" do
    path = @root.join("Changed.flac")
    path.binwrite("bytes")
    LibraryScan.new(@source).call
    item = MediaItem.in_source(@source).sole
    probe = Probe.new(@source, data: metadata("Old")) { |file| File.binwrite(file, "replacement bytes") }

    assert_nil probe.read(item)
    assert_nil item.reload.file_metadata
  end

  test "a changed indexed revision prevents a concurrent probe from overwriting newer metadata" do
    path = @root.join("Changed.flac")
    path.binwrite("bytes")
    LibraryScan.new(@source).call
    item = MediaItem.in_source(@source).sole
    probe = Probe.new(@source, data: metadata("Old")) do
      newer = MediaItem.find(item.id)
      newer.update!(byte_size: newer.byte_size + 1)
      save_metadata(newer, "Newer")
    end

    assert_nil probe.read(item)
    assert_equal metadata("Newer"), item.reload.file_metadata.data
    assert_equal item.byte_size, item.file_metadata.byte_size
  end

  test "a retyped row during the probe rejects the stale response and still probes the next item" do
    @root.join("First.flac").binwrite("bytes")
    @root.join("Next.flac").binwrite("bytes")
    LibraryScan.new(@source).call
    first = MediaItem.in_source(@source).find_by!(title: "First")
    next_item = MediaItem.in_source(@source).find_by!(title: "Next")
    probe = Probe.new(@source, data: metadata("Old")) do |path|
      MediaItem.where(id: first.id).update_all(kind: "video") if File.basename(path) == "First.flac"
    end
    assert_equal 1, probe.refresh
    assert_instance_of Video, MediaItem.find(first.id)
    assert_nil MediaItem.find(first.id).file_metadata
    assert_equal metadata("Old"), next_item.reload.file_metadata.data
  end

  test "unattended metadata probe kills and reaps a hanging subprocess without publishing" do
    @root.join("Hanging.mp4").write("bytes")
    LibraryScan.new(@source).call
    item = MediaItem.in_source(@source).sole
    pidfile = @root.join("pid")
    command = [RbConfig.ruby, "-e", "File.write(ARGV.first, Process.pid); sleep 60", "--", pidfile.to_s]
    probe = MediaProbe.new(@source, command: command, timeout: 0.5)
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    assert_nil probe.read(item)
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - start, :<, 3
    assert_raises(Errno::ESRCH) { Process.kill(0, Integer(pidfile.read)) }
    assert_nil item.reload.file_metadata
  end

  test "unattended metadata probe caps subprocess output and rejects oversized data" do
    @root.join("Oversized.mp4").write("bytes")
    LibraryScan.new(@source).call
    item = MediaItem.in_source(@source).sole
    command = [RbConfig.ruby, "-e", 'STDOUT.write("x" * 2_000_000)', "--"]

    assert_nil MediaProbe.new(@source, command: command, timeout: 3).read(item)
    assert_nil item.reload.file_metadata
  end

  private

  def metadata(genre)
    { "format" => { "tags" => { "GENRE" => genre }, "duration" => "2" } }
  end

  def save_metadata(item, genre)
    item.create_file_metadata!(byte_size: item.byte_size, file_modified_at: item.file_modified_at, data: metadata(genre))
  end
end
