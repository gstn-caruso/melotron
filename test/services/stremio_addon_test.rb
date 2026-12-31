require "test_helper"

class StremioAddonTest < ActiveSupport::TestCase
  test "only publicly routed HTTPS endpoints without credentials or tokens are accepted" do
    assert StremioEndpoint.parse("https://addon.example.org/manifest.json")
    %w[http://addon.example.org/manifest.json https://localhost/manifest.json https://127.0.0.1/manifest.json https://addon.example.org:8443/manifest.json https://user:pass@addon.example.org/manifest.json https://addon.example.org/manifest.json?token=secret].each do |url|
      assert_nil StremioEndpoint.parse(url), url
    end
    %w[127.0.0.1 10.0.0.1 100.64.0.1 169.254.169.254 192.168.0.1 198.18.0.1 ::1 ::ffff:127.0.0.1 fc00::1 fe80::1].each do |ip|
      refute StremioEndpoint.public_ip?(ip), ip
    end
    assert StremioEndpoint.public_ip?("8.8.8.8")
    assert StremioEndpoint.public_ip?("2606:4700:4700::1111")
  end
end

class StremioProtocolTest < ActiveSupport::TestCase
  class FakeTransport
    def initialize(responses) = @responses = responses
    def get(uri) = @responses.fetch(uri.to_s)
    def public_origin?(origin) = origin == "https://video.example.org"
  end

  test "manifest capabilities determine catalog searches and IMDb stream resources" do
    transport = FakeTransport.new({
      "https://addon.example.org/base/manifest.json" => {
        "id" => "fixture", "name" => "Fixture", "types" => %w[movie series],
        "resources" => ["catalog", { "name" => "stream", "types" => ["movie"], "idPrefixes" => ["tt"] }],
        "catalogs" => [{"id" => "top", "type" => "movie", "extra" => [{"name" => "search", "isRequired" => true}]}]
      },
      "https://addon.example.org/base/catalog/movie/top/search=hello%20world.json" => {
        "metas" => [{"type" => "movie", "id" => "tt1234567", "name" => "Fixture"}]
      },
      "https://addon.example.org/base/stream/movie/tt1234567.json" => {
        "streams" => [{"url" => "https://video.example.org/fixture.mp4", "name" => "Official"},
          {"url" => "https://evil.example.org/fixture.mp4"}, {"infoHash" => "abcd"},
          {"url" => "https://video.example.org/token.mp4?secret=1"},
          {"externalUrl" => "https://video.example.org/"}]
      }
    })
    addon = StremioProtocol.new("https://addon.example.org/base/manifest.json", "https://video.example.org", transport: transport)
    assert_equal ["Fixture"], addon.catalog("movie", "top", "hello world").map { it.fetch("name") }
    assert_empty addon.catalog("movie", "top", "")
    assert_empty addon.streams("series", "tt1234567:1:1")
    assert_equal ["Official"], addon.streams("movie", "tt1234567").map { it.fetch(:name) }
  end
end

class StremioCinemetaTest < ActiveSupport::TestCase
  test "official Cinemeta popular catalog uses its known catalog host without following redirects" do
    transport = StremioProtocolTest::FakeTransport.new({
      "https://v3-cinemeta.strem.io/manifest.json" => {
        "id" => "cinemeta", "name" => "Cinemeta", "types" => ["movie"], "resources" => ["catalog"],
        "catalogs" => [{"type" => "movie", "id" => "top", "extra" => [{"name" => "search"}]}]
      },
      "https://cinemeta-catalogs.strem.io/top/catalog/movie/top.json" => {
        "metas" => [{"id" => "tt1234567", "name" => "Film", "type" => "movie"}]
      }
    })
    protocol = StremioProtocol.new("https://v3-cinemeta.strem.io/manifest.json", nil, transport: transport)
    titles = protocol.catalog("movie", "top", "")
    assert_equal ["Film"], titles.map { it.fetch("name") }
    assert_equal "https://images.metahub.space/poster/medium/tt1234567/img", titles.first.fetch("poster")
  end
end
