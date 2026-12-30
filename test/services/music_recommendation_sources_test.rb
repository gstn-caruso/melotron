require "test_helper"
require Rails.root.join("lib/melotron_codex_saga/music_research_sources")

class MusicRecommendationSourcesTest < ActiveSupport::TestCase
  SEED = "12345678-abcd-abcd-abcd-123456789abc"
  ARTIST = "22222222-abcd-abcd-abcd-222222222222"
  RECORDING = "33333333-abcd-abcd-abcd-333333333333"
  Fake = Struct.new(:response, :calls) do
    def get(url, **params)
      calls << [url, params]
      response
    end
  end

  test "artist identity is resolved by exact work and singular matching credit only" do
    work = "https://musicbrainz.org/release/#{RECORDING}"
    client = Fake.new({ "id" => RECORDING, "artist-credit" => [{ "name" => "Seed", "artist" => { "id" => SEED, "name" => "Seed" } }] }, [])
    source = MusicBrainzRecommendationArtists.new(client)
    assert_equal SEED, source.resolve(work, name: "Seed").id
    assert_equal [["https://musicbrainz.org/ws/2/release/#{RECORDING}", { fmt: "json", inc: "artist-credits" }]], client.calls
    assert_nil source.resolve(work, name: "Wrong")
    client.response["artist-credit"] << { "name" => "Other", "artist" => { "id" => ARTIST } }
    assert_nil source.resolve(work, name: "Seed")
    assert_nil source.resolve("https://other.test/release/#{RECORDING}", name: "Seed")
  end

  test "ListenBrainz relation preserves source identity and reports listens separately from similarity" do
    response = { ARTIST => [{ "recording_mbid" => RECORDING, "similar_artist_mbid" => ARTIST,
      "similar_artist_name" => "Artist", "total_listen_count" => 123 }] }
    client = Fake.new(response, [])
    result = MelotronCodexSaga::MusicResearchSources.new(client).similar(SEED).sole
    assert_equal ARTIST, result.fetch("artist_id")
    assert_equal "listenbrainz_similar_artist", result.fetch("relation")
    assert_equal SEED, result.fetch("seed_artist_id")
    assert_equal 123, result.fetch("sample_recording_listens")
    refute result.key?("similarity_score")
    assert_equal [["https://api.listenbrainz.org/1/lb-radio/artist/#{SEED}",
      { mode: "medium", max_similar_artists: 5, max_recordings_per_artist: 1 }]], client.calls
  end

  test "download rejects noncanonical paths and query parameters before opening network" do
    download = MelotronCodexSaga::MusicResearchSources::Download.new
    assert_raises(MelotronCodexSaga::Unavailable) { download.get("https://localhost/ws/2/artist/#{SEED}", fmt: "json", inc: "genres+artist-rels") }
    assert_raises(MelotronCodexSaga::Unavailable) { download.get("https://musicbrainz.org/ws/2/artist/#{SEED}", fmt: "json", inc: "user-tags") }
    assert_raises(MelotronCodexSaga::Unavailable) { download.get("https://musicbrainz.org/ws/2/artist/../#{SEED}", fmt: "json", inc: "genres+artist-rels") }
  end

  test "legacy identity binding preserves source timestamps and names, only explicit allowed artist" do
    track = MediaItem.create!(source_key: "fixture", title: "Song", kind: "track", artist: "Seed",
      relative_path: "Song.flac", category: "Música", search_text: "song", scan_token: "test", byte_size: 1, file_modified_at: Time.current)
    work = "https://musicbrainz.org/recording/#{RECORDING}"
    track.record_catalog_metadata("musicbrainz", { "url" => work, "genres" => ["jazz"], "credits" => { "artist" => [{"name" => "Seed"}] } })
    before = track.imported_metadata.fetch("musicbrainz")
    client = Fake.new({ "id" => RECORDING, "artist-credit" => [{ "name" => "Seed", "artist" => { "id" => SEED, "name" => "Seed" } }] }, [])
    resolver = MusicBrainzRecommendationArtists.new(client)
    assert_nil resolver.bind(track, allowed: [ARTIST])
    assert_equal before, track.reload.imported_metadata.fetch("musicbrainz")
    assert resolver.bind(track, allowed: [SEED])
    after = track.reload.imported_metadata.fetch("musicbrainz")
    assert_equal before.except("credits"), after.except("credits")
    assert_equal [SEED, "Seed"], MusicRecommendationSeeds.artist_for(track)
  end

  test "malformed provider response cannot manufacture a relation" do
    response = { ARTIST => [{ "recording_mbid" => RECORDING, "similar_artist_mbid" => SEED,
      "similar_artist_name" => "Artist", "total_listen_count" => 5 }] }
    assert_raises(MelotronCodexSaga::Unavailable) { MelotronCodexSaga::MusicResearchSources.new(Fake.new(response, [])).similar(SEED) }
  end
end
