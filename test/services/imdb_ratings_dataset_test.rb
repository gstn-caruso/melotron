require "test_helper"
require "net/http"
require "zlib"

class ImdbRatingsDatasetTest < ActiveSupport::TestCase
  test "daily download requests only the official ratings gzip and reads only wanted titles" do
    body = Zlib.gzip("tconst\taverageRating\tnumVotes\ntt1000001\t7.8\t100\ntt1000002\t9.2\t10\ntt1000003\t0.2\t3\n")
    requests = []
    response = Net::HTTPOK.new("1.1", "200", "OK")
    response["Content-Length"] = body.bytesize.to_s
    response.define_singleton_method(:read_body) { |&block| block.call(body) }
    connection = Object.new
    connection.define_singleton_method(:request) do |request, &block|
      requests << request.path
      block.call(response)
    end
    transport = Object.new
    transport.define_singleton_method(:start) do |host, _port, **options, &block|
      requests << [host, options[:use_ssl]]
      block.call(connection)
    end
    dataset = ImdbRatingsDataset.new(http: transport)
    assert_empty dataset.ratings_for([])
    assert_empty requests
    assert_equal({ "tt1000001" => [7.8, 100] }, dataset.ratings_for(%w[tt1000001 tt1000003]))
    assert_equal [["datasets.imdbws.com", true], "/title.ratings.tsv.gz"], requests
  end

  test "daily job is scheduled in production only at 05 UTC" do
    require "fugit"
    recurring = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml"))
    assert_not recurring.fetch("development").key?("refresh_imdb_ratings")
    assert_not recurring.fetch("production").key?("capture_imdb_ratings")
    job = recurring.fetch("production").fetch("refresh_imdb_ratings")
    assert_equal "RefreshImdbRatingsJob", job.fetch("class")
    cron = Fugit.parse(job.fetch("schedule"))
    assert_equal Time.utc(2026, 12, 29, 5), cron.next_time(Time.utc(2026, 12, 29, 4)).utc
  end
  test "obsolete queued capture is a safe no-op" do
    assert_no_difference("ImdbRatingObservation.count") { CaptureImdbRatingsJob.perform_now }
  end
end
