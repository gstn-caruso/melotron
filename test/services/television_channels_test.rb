require "test_helper"
require "tmpdir"

class TelevisionChannelsTest < ActiveSupport::TestCase
  def row(**overrides)
    { "country" => "AR", "name" => "Fixture channel", "official_url" => "https://example.com/live" }.merge(overrides.stringify_keys)
  end

  test "explicit local authorization is required for a credential-free direct format" do
    map = TelevisionMap.new
    signal = row(stream_url: "https://media.example.com/live.m3u8", authorized: true)
    assert_nil TelevisionSignal.from(signal, map: map)
    channel = TelevisionSignal.from(signal, map: map, local: true)
    assert channel.direct?
    assert_equal "application/vnd.apple.mpegurl", channel.mime_type
    assert_nil TelevisionSignal.from(signal.except("authorized"), map: map, local: true)
    %w[javascript:alert(1) http://example.com/live.m3u8 https://user:pass@example.com/live.m3u8 https://example.com/live.m3u8?token=secret https://example.com/live.m3u8#fragment https://127.0.0.1/live.m3u8 https://machine.local/live.mp4 https://example.com/download].each do |url|
      assert_nil TelevisionSignal.from(signal.merge("stream_url" => url), map: map, local: true)
    end
    assert_nil TelevisionSignal.from(row(country: "ZZ"), map: map)
    assert_nil TelevisionSignal.from(row(name: "<script>"), map: map)
    assert_nil TelevisionSignal.from(row(official_url: "javascript:alert(1)"), map: map)
  end

  test "embedded playback accepts only an explicitly authorized exact YouTube video ID" do
    map = TelevisionMap.new
    authorized = row(youtube_id: "hw4uHyct4vg", authorized: true)
    channel = TelevisionSignal.from(authorized, map: map)
    assert channel.embedded?
    assert channel.playable?
    refute channel.direct?
    assert_nil TelevisionSignal.from(authorized.except("authorized"), map: map, local: true)
    assert TelevisionSignal.from(authorized.merge("official_url" => "https://www.youtube.com/watch?v=hw4uHyct4vg"), map: map).playable?
    ["https://example.com/watch?v=hw4uHyct4vg", "https://www.youtube.com/watch?v=abcdefghijk", "https://www.youtube.com/watch?v=hw4uHyct4vg&token=secret", "https://www.youtube.com/other?v=hw4uHyct4vg"].each do |url|
      assert_nil TelevisionSignal.from(authorized.merge("official_url" => url), map: map)
    end
    assert_nil TelevisionSignal.from(authorized.merge("stream_url" => "https://example.com/stream.m3u8"), map: map, local: true)
    ["https://example.com/embed/hw4uHyct4vg", "bad/ID_here", "hw4uHyct4vg?autoplay=1", "hw4uHyct4vg\n"].each do |id|
      assert_nil TelevisionSignal.from(authorized.merge("youtube_id" => id), map: map, local: true)
    end
  end

  test "only an explicitly supported broadcaster embed provider is accepted" do
    map = TelevisionMap.new
    authorized = row(country: "BR", name: "TV Câmara", official_url: "https://www.camara.leg.br/tv/como-sintonizar", official_embed: "camara", authorized: true)
    channel = TelevisionSignal.from(authorized, map: map)
    assert_equal "camara", channel.embed_provider
    assert_equal "https://www2.camara.leg.br/camaranoticias/tv/embedAoVivo.html", channel.frame_source
    assert_nil TelevisionSignal.from(authorized.merge("country" => "AR"), map: map, local: true)
    brasil = row(country: "BR", name: "TV Brasil", official_url: "https://tvbrasil.ebc.com.br/webtv/", official_embed: "tvbrasil", authorized: true)
    assert_equal "https://aovivo.ebc.com.br/embed-tvbrasil.html", TelevisionSignal.from(brasil, map: map).frame_source
    assert_nil TelevisionSignal.from(authorized.merge("official_embed" => "https://example.com/embed"), map: map, local: true)
    assert_nil TelevisionSignal.from(authorized.except("authorized"), map: map, local: true)
    assert_nil TelevisionSignal.from(authorized.merge("youtube_id" => "hw4uHyct4vg"), map: map, local: true)
  end

  test "directory filters disabled and invalid database entries" do
    # Normalize only this country inside the test transaction. CI db:prepare
    # installs defaults, while a schema-loaded test database may not have them.
    TelevisionChannel.where(country: "AR").update_all(enabled: false)
    map = TelevisionMap.new
    TelevisionChannel.create!(row)
    TelevisionChannel.create!(row(name: "Second", official_url: "https://example.com/second", enabled: false))
    invalid = TelevisionChannel.create!(row(name: "Third", official_url: "https://example.com/third"))
    invalid.update_column(:stream_url, "javascript:alert(1)")
    directory = TelevisionChannels.new(map: map)
    assert directory.configuration_problem?
    assert_equal ["Fixture channel"], directory.for(map.country("AR")).map(&:name)
    refute directory.any_playable_for?(map.country("AR"))
  end

  test "map includes local geometry and tiny-country points under unique selectable codes" do
    map = TelevisionMap.new
    assert_equal 250, map.countries.size
    %w[BV CC CV CX GF HM MS NF RE SJ UM YT].each { |code| assert map.country(code), code }
    assert_equal "Cabo Verde", map.country("CV").name(:es)
    assert_nil map.country("CV").path
    assert_nil map.country("CV").point
    assert map.country("XK")
    assert_equal map.countries.map(&:code).uniq, map.countries.map(&:code)
    assert map.country("AR").path.present?
    assert map.country("VA")&.point.present?
    assert_nil map.country(["AR"])
    assert_nil map.country("ZZ")
  end
end
