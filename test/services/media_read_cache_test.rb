require "test_helper"
require "tempfile"

class MediaReadCacheTest < ActiveSupport::TestCase
  class Body
    attr_reader :read, :closed

    def initialize(content)
      @content = content
    end

    def each
      @read = true
      yield @content
    end

    def close
      @closed = true
    end
  end

  setup do
    @entry = MediaItem.new(id: 7, source_key: "source", scan_token: "scan")
    @store = ActiveSupport::Cache::MemoryStore.new
    @cache = MediaReadCache.new(@entry, cache: @store)
  end

  test "a large body is delegated without reading or closing it early" do
    body = Body.new("never read")
    assert_same body, @cache.file_body("not opened", body, length: 1.megabyte + 1, range: nil)
    assert_not body.read
    assert_not body.closed
  end

  test "small cached bodies close the original even on cache hits" do
    Tempfile.create do |file|
      file.write("abc")
      file.flush
      original = Body.new("abc")
      assert_equal ["abc"], @cache.file_body(file.path, original, length: 3, range: nil)
      assert original.read
      assert original.closed
      cache_hit = Body.new("not read")
      assert_equal ["abc"], @cache.file_body(file.path, cache_hit, length: 3, range: nil)
      assert_not cache_hit.read
      assert cache_hit.closed
    end
  end

  test "incomplete bodies are not cached" do
    Tempfile.create do |file|
      partial = Body.new("ab")
      assert_equal ["ab"], @cache.file_body(file.path, partial, length: 3, range: nil)
      assert partial.closed
      complete = Body.new("abc")
      assert_equal ["abc"], @cache.file_body(file.path, complete, length: 3, range: nil)
      assert complete.read
      assert complete.closed
    end
  end
end
