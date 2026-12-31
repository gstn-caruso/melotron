require "test_helper"
require "tmpdir"

class TelevisionChannelsTest < ActiveSupport::TestCase
  def row(**overrides)
    { "country" => "AR", "name" => "Fixture channel", "official_url" => "https://example.com/live" }.merge(overrides.stringify_keys)
  end

  test "explicit local authorization is required for a credential-free direct format" do
    map = TelevisionMap.new
    signal = row(stream_url: "https://media.example.com/live.m3u8", authorized: true)
    assert_nil TelevisionChannel.from(signal, map: map)
    channel = TelevisionChannel.from(signal, map: map, local: true)
    assert channel.direct?
    assert_equal "application/vnd.apple.mpegurl", channel.mime_type
    assert_nil TelevisionChannel.from(signal.except("authorized"), map: map, local: true)
    %w[javascript:alert(1) http://example.com/live.m3u8 https://user:pass@example.com/live.m3u8 https://example.com/live.m3u8?token=secret https://example.com/live.m3u8#fragment https://127.0.0.1/live.m3u8 https://machine.local/live.mp4 https://example.com/download].each do |url|
      assert_nil TelevisionChannel.from(signal.merge("stream_url" => url), map: map, local: true)
    end
    assert_nil TelevisionChannel.from(row(country: "ZZ"), map: map)
    assert_nil TelevisionChannel.from(row(name: "<script>"), map: map)
    assert_nil TelevisionChannel.from(row(official_url: "javascript:alert(1)"), map: map)
  end

  test "embedded playback accepts only an explicitly authorized exact YouTube video ID" do
    map = TelevisionMap.new
    authorized = row(youtube_id: "hw4uHyct4vg", authorized: true)
    channel = TelevisionChannel.from(authorized, map: map)
    assert channel.embedded?
    assert channel.playable?
    refute channel.direct?
    assert_nil TelevisionChannel.from(authorized.except("authorized"), map: map, local: true)
    assert_nil TelevisionChannel.from(authorized.merge("stream_url" => "https://example.com/stream.m3u8"), map: map, local: true)
    ["https://example.com/embed/hw4uHyct4vg", "bad/ID_here", "hw4uHyct4vg?autoplay=1", "hw4uHyct4vg\n"].each do |id|
      assert_nil TelevisionChannel.from(authorized.merge("youtube_id" => id), map: map, local: true)
    end
  end

  test "only an explicitly supported broadcaster embed provider is accepted" do
    map = TelevisionMap.new
    authorized = row(country: "BR", name: "TV Câmara", official_url: "https://www.camara.leg.br/tv/como-sintonizar", official_embed: "camara", authorized: true)
    channel = TelevisionChannel.from(authorized, map: map)
    assert_equal "camara", channel.embed_provider
    assert_equal "https://www2.camara.leg.br/camaranoticias/tv/embedAoVivo.html", channel.frame_source
    assert_nil TelevisionChannel.from(authorized.merge("country" => "AR"), map: map, local: true)
    brasil = row(country: "BR", name: "TV Brasil", official_url: "https://tvbrasil.ebc.com.br/webtv/", official_embed: "tvbrasil", authorized: true)
    assert_equal "https://aovivo.ebc.com.br/embed-tvbrasil.html", TelevisionChannel.from(brasil, map: map).frame_source
    assert_nil TelevisionChannel.from(authorized.merge("official_embed" => "https://example.com/embed"), map: map, local: true)
    assert_nil TelevisionChannel.from(authorized.except("authorized"), map: map, local: true)
    assert_nil TelevisionChannel.from(authorized.merge("youtube_id" => "hw4uHyct4vg"), map: map, local: true)
  end

  test "directory keeps bundled verified links, validates local entries and rejects oversized or symlink input" do
    map = TelevisionMap.new
    Dir.mktmpdir do |root|
      bundled = Pathname.new(root).join("bundled.json")
      local = Pathname.new(root).join("local.json")
      bundled.write([row].to_json)
      local.write([row(name: "Conflict", authorized: true, stream_url: "https://example.com/live.m3u8"),
        row(name: "Second", official_url: "https://example.com/second", authorized: true, stream_url: "https://example.com/second.m3u8"),
        row(country: "ZZ")].to_json)
      directory = TelevisionChannels.new(map: map, bundled: bundled, local: local)
      assert directory.configuration_problem?
      assert_equal ["Second", "Fixture channel"], directory.for(map.country("AR")).map(&:name)
      assert directory.for(map.country("AR")).first.direct?
      refute directory.for(map.country("AR")).last.direct?
      local.write("")
      empty = TelevisionChannels.new(map: map, bundled: bundled, local: local)
      assert empty.configuration_problem?
      assert_equal 1, empty.for(map.country("AR")).size
      local.write(" " * (TelevisionChannels::MAX_BYTES + 1))
      oversized = TelevisionChannels.new(map: map, bundled: bundled, local: local)
      assert oversized.configuration_problem?
      assert_equal ["Fixture channel"], oversized.for(map.country("AR")).map(&:name)
      local.unlink
      File.symlink(bundled, local)
      symlink = TelevisionChannels.new(map: map, bundled: bundled, local: local)
      assert symlink.configuration_problem?
      assert_equal 1, symlink.for(map.country("AR")).size
    end
  end

  test "map includes local geometry and tiny-country points under unique selectable codes" do
    map = TelevisionMap.new
    assert_operator map.countries.size, :>, 190
    assert_equal map.countries.map(&:code).uniq, map.countries.map(&:code)
    assert map.country("AR").path.present?
    assert map.country("VA")&.point.present?
    assert_nil map.country(["AR"])
    assert_nil map.country("ZZ")
  end
end
