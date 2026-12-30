require "test_helper"
require "tmpdir"

class PendingMediaProbeTest < ActiveSupport::TestCase
  FakeProbe = Data.define(:source, :fail_id, :calls) do
    def pending_items = MediaProbe.new(source).pending_items

    def read(item)
      calls << item.id
      return if item.id == fail_id

      item.create_file_metadata!(**MediaFileRevision.of(item).to_h, data: { "format" => { "duration" => "10" } })
    end
  end

  test "probe skips current metadata and advances past failures with bounded retry" do
    Dir.mktmpdir do |root|
      source = MediaSource.new(location: root)
      %w[one two three].each { |name| Pathname(root).join("#{name}.mp4").write("video") }
      LibraryScan.new(source).call
      one, three, two = MediaItem.in_source(source).order(:relative_path)
      one.create_file_metadata!(**MediaFileRevision.of(one).to_h, data: { "format" => { "duration" => "2" } })
      calls = []
      probe = FakeProbe.new(source, three.id, calls)
      state = Rails.root.join("tmp", "probe-#{source.key}.json")
      scan = -> { PendingMediaProbe.new(source, probe: probe, state_path: state).call }

      travel_to(Time.utc(2026, 12, 30, 5)) do
        assert_equal 1, scan.call
        assert_equal [three.id, two.id].sort, calls.sort
        travel 5.minutes
        assert_equal 0, scan.call
        assert_equal 1, calls.count(three.id)
        travel 5.minutes
        assert_equal 0, scan.call
        assert_equal 1, calls.count(three.id)
        travel 1.hour
        assert_equal 0, scan.call
        assert_equal 2, calls.count(three.id)
      end
    ensure
      FileUtils.rm_f(state)
    end
  end
end
