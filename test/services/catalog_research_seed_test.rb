require "test_helper"

class CatalogResearchSeedTest < ActiveSupport::TestCase
  setup { @source = MediaSource.new }
  MBID = "11111111-aaaa-aaaa-aaaa-111111111111"

  test "catalogue seeds require exact identity; unverified filenames and manual local saga titles never become public search terms" do
    film = movie("Private folder", "tt1000001")
    assert_nil CatalogResearchSeed.for(film)
    film.create_imdb_title_match!(imdb_id: "tt1000001", media_identity: film.imdb_identity)
    film.reload
    film.record_catalog_metadata("wikidata", {"url"=>"https://www.wikidata.org/wiki/Q1", "imdb_id"=>"tt1000001",
      "franchise"=>{"id"=>"Q99","title"=>"Public franchise"}}, input_id:"tt1000001")
    assert_equal "Q1", CatalogResearchSeed.for(film.reload).wikidata_qid
    other = movie("Private second folder", "tt1000002")
    other.create_imdb_title_match!(imdb_id: "tt1000002", media_identity: other.imdb_identity)
    other.reload
    saga = CatalogSaga.create!(source_key: @source.key, root_path: "Private root", title:"My curated group")
    saga.members.create!(media_item: film, role:"movie", evidence:"manual")
    saga.members.create!(media_item: other, role:"movie", evidence:"manual")
    assert_nil CatalogResearchSeed.for(saga)
    other.record_catalog_metadata("wikidata", {"imdb_id"=>"tt1000002","franchise"=>{"id"=>"Q99","title"=>"Public franchise"}}, input_id:"tt1000002")
    seed = CatalogResearchSeed.for(saga.reload)
    assert_equal "saga:Q99", seed.reference
    assert_equal "Q99", seed.wikidata_qid
    assert CatalogResearchInventory.new(@source).current?(seed)
    other.record_catalog_metadata("wikidata", {"imdb_id"=>"tt1000002","franchise"=>{"id"=>"Q98","title"=>"Different"}}, input_id:"tt1000002")
    assert_nil CatalogResearchSeed.for(saga.reload)
  end

  test "verified album release group and exact persisted artist credit produce distinct reusable identities" do
    album = MediaCollection.create!(source_key:@source.key, kind:"album", title:"Album", artist:"Artist",
      relative_path:"Music/Artist/Album", category:"Music", search_text:"album", scan_token:"fixture")
    assert_nil CatalogResearchSeed.for(album)
    album.record_catalog_metadata("musicbrainz", {"url"=>"https://musicbrainz.org/release-group/#{MBID}", "release_group_id"=>MBID,
      "credits"=>{"artist"=>[{"name"=>"Artist","musicbrainz_id"=>"22222222-aaaa-aaaa-aaaa-222222222222"}]}})
    seed = CatalogResearchSeed.for(album.reload)
    assert_equal "album:#{MBID}", seed.reference
    artist = CatalogResearchSeed.artist(album)
    assert_equal "artist", artist.kind
    inventory = CatalogResearchInventory.new(@source)
    assert_equal [seed.reference, artist.reference].sort, inventory.seeds.map(&:reference).sort
    assert inventory.current?(seed)
    assert inventory.current?(artist)
  end

  test "general job transport emits distinct public-only envelope" do
    film = movie("Private folder", "tt1000001")
    film.create_imdb_title_match!(imdb_id: "tt1000001", media_identity: film.imdb_identity)
    film.reload
    film.record_catalog_metadata("wikidata", {"url"=>"https://www.wikidata.org/wiki/Q1","imdb_id"=>"tt1000001"}, input_id:"tt1000001")
    seed = CatalogResearchSeed.for(film.reload)
    calls = []
    transport = Object.new
    transport.define_singleton_method(:generate) do |envelope|
      calls << envelope
      {"publication"=>{"seed_qid"=>"Q1","seed_title"=>"Public title","recommendations"=>[]},"attempt"=>{"turn_started"=>true,"tokens"=>nil}}
    end
    names = %w[MELOTRON_ENTITY_RESEARCH_ENABLED MELOTRON_ENTITY_RESEARCH_SOCKET]
    old = ENV.to_h.slice(*names)
    ENV.update("MELOTRON_ENTITY_RESEARCH_ENABLED"=>"1","MELOTRON_ENTITY_RESEARCH_SOCKET"=>"/nonexistent")
    model = CatalogEntityResearchModel.new(seed, source: @source, transport: transport)
    assert_equal "Q1", model.generate(reference: seed.reference).fetch("seed_qid")
    assert_equal({"version"=>1,"kind"=>"catalog_entity_research","reference"=>"movie:tt1000001","wikidata_qid"=>"Q1"}, calls.sole)
  ensure
    names&.each { |name| ENV[name] = old[name] }
  end

  private

  def movie(title,id)
    MediaItem.create!(source_key:@source.key,kind:"movie",relative_path:"Movies/#{title}.mp4",category:"Movies",
      title:title,search_text:title,imdb_id:id,scan_token:"fixture",byte_size:100,file_modified_at:Time.current)
  end
end
