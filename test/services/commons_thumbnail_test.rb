require "test_helper"

class CommonsThumbnailTest < ActiveSupport::TestCase
  test "canonical 480 and rounded 500 pixel thumbnails only from exact official media host and file" do
    url = "https://thumb.wikimedia.org/wikipedia/commons/thumb/7/70/Example.png/500px-Example.png"
    assert CommonsThumbnail.valid?(url, filename: "Example.png")
    assert CommonsThumbnail.valid?(url.sub("thumb.wikimedia", "upload.wikimedia").sub("500px", "480px"), filename: "Example.png")
    refute CommonsThumbnail.valid?(url, filename: "Different.png")
    [url.sub("https:", "http:"), url.sub("thumb.wikimedia.org", "thumb.wikimedia.org.other.test"),
      url.sub("thumb.", "user@thumb."), url + "?token=1", url + "#fragment", url.sub("/7/70/", "/7/71/"),
      url.sub("/7/70/", "/./70/"), url.sub("Example.png/", "..%2fExample.png/"), url.sub("Example.png/", "%2e%2e/"),
      url.sub("Example.png/", "Example%252epng/"), url.sub("Example.png/", "Example%5c.png/"), url.sub("500px", "800px"),
      url.sub("500px-Example", "500px-Other"), url.sub("/commons/", "/en/")].each do |invalid|
      refute CommonsThumbnail.valid?(invalid), invalid
    end
  end
end
