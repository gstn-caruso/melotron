require "test_helper"

class MetadataProviderErrorsTest < ActiveSupport::TestCase
  class Transport
    attr_reader :urls

    def initialize(*responses)
      @responses = responses
      @urls = []
    end

    def get(url, **)
      @urls << url
      result = @responses.shift
      raise result if result.is_a?(Exception)

      result
    end
  end

  RECORDING_ID = "12345678-0000-4000-8000-123456789abc".freeze
  Track = Data.define(:kind)

  test "Cinemeta uses the designated fallback host for HTTP 307" do
    error = CatalogMetadataClient::Unavailable.new("redirected", status: 307)
    transport = Transport.new(error, { "meta" => { "id" => "tt1234567", "director" => ["Directora"] } })

    metadata = MovieCatalogMetadata.new(transport).cinemeta_series("tt1234567")

    assert_equal [{ "name" => "Directora" }], metadata.dig("credits", "director")
    assert_equal [MovieCatalogMetadata::CINEMETA, MovieCatalogMetadata::CINEMETA_LIVE].map { |host| "#{host}/meta/series/tt1234567.json" }, transport.urls
  end

  test "Cinemeta does not redirect on unrelated failures" do
    transport = Transport.new(CatalogMetadataClient::Unavailable.new("HTTP 307", status: 503))
    assert_raises(CatalogMetadataClient::Unavailable) { MovieCatalogMetadata.new(transport).cinemeta_series("tt1234567") }
    assert_equal 1, transport.urls.size
  end

  test "MusicBrainz retries HTTP 429 and 503 using their status" do
    transport = Transport.new(*[429, 503].map { |status| CatalogMetadataClient::Unavailable.new("temporary error", status: status) }, recording)
    metadata = musicbrainz(transport).details(Track.new("track"), { "musicbrainz_id" => RECORDING_ID })

    assert_equal "https://musicbrainz.org/recording/#{RECORDING_ID}", metadata["url"]
    assert_equal 3, transport.urls.size
  end

  test "MusicBrainz exhausts retries after three unsuccessful requests" do
    transport = Transport.new(*Array.new(3) { CatalogMetadataClient::Unavailable.new("busy", status: 503) })
    assert_raises(CatalogMetadataClient::Unavailable) { musicbrainz(transport).details(Track.new("track"), { "musicbrainz_id" => RECORDING_ID }) }
    assert_equal 3, transport.urls.size
  end

  test "MusicBrainz retries a busy response returned as provider data" do
    transport = Transport.new({ "error" => "Currently busy" }, recording)
    assert musicbrainz(transport).details(Track.new("track"), { "musicbrainz_id" => RECORDING_ID }).key?("url")
    assert_equal 2, transport.urls.size
  end

  test "MusicBrainz follows a permanent redirect within the provider boundary" do
    destination = "#{MusicBrainzCatalogMetadata::ENDPOINT}/recording/other"
    transport = Transport.new(CatalogMetadataClient::Moved.new("redirect", destination), recording)
    assert musicbrainz(transport).details(Track.new("track"), { "musicbrainz_id" => RECORDING_ID }).key?("url")
    assert_equal destination, transport.urls.last
  end

  test "MusicBrainz rejects a permanent redirect outside the provider boundary" do
    transport = Transport.new(CatalogMetadataClient::Moved.new("redirect", "https://example.test/other"))
    assert_raises(CatalogMetadataClient::Moved) { musicbrainz(transport).details(Track.new("track"), { "musicbrainz_id" => RECORDING_ID }) }
    assert_equal 1, transport.urls.size
  end

  test "Cinemeta keeps factual fields supplied by the verified identifier" do
    transport = Transport.new({ "meta" => { "id" => "tt1234567", "name" => "Faro", "releaseInfo" => "2020–2023", "runtime" => "45 min" } })
    metadata = MovieCatalogMetadata.new(transport).cinemeta_series("tt1234567")

    assert_equal "Faro", metadata["primary_title"]
    assert_equal 2020, metadata["start_year"]
    assert_equal 45, metadata["runtime_minutes"]
  end

  test "MusicBrainz keeps known recording title date and length with the provider identity" do
    transport = Transport.new(recording.merge("id" => RECORDING_ID, "title" => "Tema", "first-release-date" => "2021-04-03", "length" => 152000))
    metadata = musicbrainz(transport).details(Track.new("track"), { "musicbrainz_id" => RECORDING_ID })

    assert_equal "Tema", metadata["primary_title"]
    assert_equal 2021, metadata["start_year"]
    assert_in_delta 152.0 / 60, metadata["runtime_minutes"], 0.001
  end

  private

  def recording
    { "id" => RECORDING_ID, "artist-credit" => [], "relations" => [], "genres" => [], "tags" => [] }
  end

  def musicbrainz(transport)
    MusicBrainzCatalogMetadata.new(transport).tap { |provider| provider.define_singleton_method(:sleep) { |*| } }
  end
end
