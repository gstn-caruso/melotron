require "test_helper"
require "net/http"

class CatalogMetadataClientTest < ActiveSupport::TestCase
  Response = Data.define(:code, :headers, :body) do
    def [](name) = headers[name]
    def read_body = yield(body)
  end

  class Transport
    attr_reader :options, :recorded_request

    def initialize(response)
      @response = response
    end

    def start(_host, _port, **options)
      @options = options
      yield self
    end

    def request(request)
      @recorded_request = request
      yield @response
    end
  end

  test "missing metadata is not an error and timeout limits remain explicit" do
    transport = Transport.new(Response.new("404", {}, ""))
    client = CatalogMetadataClient.new(http: transport)

    assert_nil client.get("https://example.test/metadata", query: "Test")
    assert_equal({ use_ssl: true, open_timeout: 5, read_timeout: 18, max_retries: 0 }, transport.options)
    assert_equal "/metadata?query=Test", transport.recorded_request.path
    assert_match(/Melotron/, transport.recorded_request["User-Agent"])
  end

  test "HTTP errors expose numerical status and redirection location" do
    [429, 503, 307].each do |status|
      transport = Transport.new(Response.new(status.to_s, { "location" => "/other" }, ""))
      error = assert_raises(CatalogMetadataClient::Unavailable) do
        CatalogMetadataClient.new(http: transport).get("https://example.test/metadata")
      end
      assert_equal status, error.status
      assert_equal "/other", error.location
    end
  end

  test "a permanent redirect exposes its destination without following it" do
    transport = Transport.new(Response.new("301", { "location" => "/other" }, ""))
    error = assert_raises(CatalogMetadataClient::Moved) do
      CatalogMetadataClient.new(http: transport).get("https://example.test/metadata")
    end
    assert_equal 301, error.status
    assert_equal "/other", error.location
  end
  class ImageResponse < Net::HTTPOK
    def initialize(type, bytes)
      super("1.1", "200", "OK")
      self["Content-Type"] = type
      @fixture = bytes
    end
    def read_body = yield(@fixture)
  end

  test "portrait transfer is host restricted, raster MIME and bounded, no redirects" do
    url = "https://thumb.wikimedia.org/wikipedia/commons/thumb/7/70/Example.png/500px-Example.png"
    client = CatalogMetadataClient.new(http: Transport.new(ImageResponse.new("image/png", "fixture")))
    assert_equal "fixture", client.get_image(url)
    assert_raises(CatalogMetadataClient::Unavailable) { client.get_image("https://example.test/file") }
    assert_raises(CatalogMetadataClient::Unavailable) do
      CatalogMetadataClient.new(http: Transport.new(ImageResponse.new("image/svg+xml", "<svg/>"))).get_image(url)
    end
    assert_raises(CatalogMetadataClient::Unavailable) do
      CatalogMetadataClient.new(http: Transport.new(ImageResponse.new("image/png", "a" * (CatalogPersonProfile::MAX_BYTES + 1)))).get_image(url)
    end
    assert_raises(CatalogMetadataClient::Unavailable) do
      CatalogMetadataClient.new(http: Transport.new(Response.new("307", { "location" => "https://elsewhere.test/file" }, ""))).get_image(url)
    end
  end

  test "unscaled image requires validated evidence, exact body size and MIME, no redirect or generic path admission" do
    clean = "https://upload.wikimedia.org/wikipedia/commons/7/70/Example.png"
    raw = "#{clean}?utm_source=commons.wikimedia.org&utm_campaign=imageinfo&utm_content=thumbnail_unscaled"
    bytes = "fixture pixels".b
    image = CommonsUnscaledImage.from_imageinfo({ "thumburl" => raw, "mime" => "image/png",
      "size" => bytes.bytesize, "width" => 1, "height" => 1 }, filename: "Example.png")
    assert image&.valid?
    transport = Transport.new(ImageResponse.new("image/png", bytes))
    client = CatalogMetadataClient.new(http: transport)
    assert_raises(CatalogMetadataClient::Unavailable) { client.get_image(clean) }
    assert_nil transport.recorded_request
    assert_equal bytes, client.get_unscaled_image(image)
    assert_equal "/wikipedia/commons/7/70/Example.png", transport.recorded_request.path
    [ImageResponse.new("image/jpeg", bytes), ImageResponse.new("image/png", bytes + "x"),
      ImageResponse.new("image/png", bytes[0...-1]), Response.new("307", { "location" => "https://elsewhere.test/file" }, "")].each do |response|
      assert_raises(CatalogMetadataClient::Unavailable) do
        CatalogMetadataClient.new(http: Transport.new(response)).get_unscaled_image(image)
      end
    end
    [image.with(url: clean.sub("upload.wikimedia.org", "other.invalid")), image.with(size: CatalogPersonProfile::MAX_BYTES + 1),
      image.with(url: raw), image.with(url: clean.sub("7/70", "7/71")), image.with(width: 4097)].each do |invalid|
      assert_raises(CatalogMetadataClient::Unavailable) { client.get_unscaled_image(invalid) }
    end
  end

end
