ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

module ActiveSupport
  class TestCase
    # LibraryScan tests share storage/library-scan.lock, so run serially by default.
    # Rails still honors PARALLEL_WORKERS when explicitly requested.
    parallelize(workers: 1)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Add more helper methods to be used by all tests here...
  end
end

# Synthetic fixtures simulating measured browser playback against indexed media
# metadata. Never read real audio/video to fabricate test completion.
class ActionDispatch::IntegrationTest
  def playback_evidence(item, profile:, id:, duration:, ranges:)
    MediaFileMetadata.find_or_create_by!(media_item: item) do |metadata|
      metadata.assign_attributes(**MediaFileRevision.of(item).to_h, data: { "format" => { "duration" => duration.to_s } })
    end
    measured = ranges.sum { |start, finish| finish - start }
    months = measured.positive? ? { Time.current.utc.to_date.beginning_of_month.iso8601 => measured } : {}
    { duration: duration, playback_id: id, playback_profile_id: profile.id, playback_consumption: { id: id, months: months },
      playback_coverage: { id: id, ranges: ranges } }
  end
end
