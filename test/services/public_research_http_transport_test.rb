require "test_helper"
require Rails.root.join("lib/melotron_codex_saga/screen_research_sources")
require Rails.root.join("lib/melotron_codex_saga/music_research_sources")

class PublicResearchHttpTransportTest < ActiveSupport::TestCase
  include MelotronCodexSaga
  MBID = "11111111-aaaa-aaaa-aaaa-111111111111"

  # Mimics Net::HTTP#request: yields an HTTPResponse and returns that response,
  # NOT the block value. No socket, DNS or actual HTTP request is opened.
  class Http
    attr_accessor :use_ssl, :verify_mode, :open_timeout, :read_timeout, :max_retries
    attr_reader :requests, :connections

    def initialize(response)
      @response, @requests, @connections = response, [], []
    end
    def new(*args)
      @connections << args
      self
    end
    def start
      yield self
    end
    def request(request)
      @requests << request
      yield @response
      @response
    end
  end

  test "WDQS transport returns streamed parsed bindings rather than HTTPResponse and source reads exact verified identity" do
    json = {"head"=>{"vars"=>["seedLabel"]},"results"=>{"bindings"=>[{"seedLabel"=>{"type"=>"literal","value"=>"Seed"}}]}}
    http = Http.new(response(json.to_json, content_type:"application/sparql-results+json; charset=utf-8"))
    download = ScreenResearchSources::Download.new(http:http)
    assert_equal json, download.query("SELECT * WHERE {}")
    assert_equal [["query.wikidata.org",443,nil]], http.connections
    assert_equal 0, http.max_retries
    assert_equal true, http.use_ssl
    assert_equal OpenSSL::SSL::VERIFY_PEER, http.verify_mode
    bindings = {"seedLabel"=>"Seed", "candidate"=>"http://www.wikidata.org/entity/Q2", "candidateLabel"=>"Related",
      "class"=>"http://www.wikidata.org/entity/Q11424", "imdb"=>"tt1000002", "year"=>"1980",
      "value"=>"http://www.wikidata.org/entity/Q99", "valueLabel"=>"Public director"}.transform_values { |value| {"type"=>"literal","value"=>value} }
    payload = {"results"=>{"bindings"=>[bindings]}}
    source = ScreenResearchSources.new(ScreenResearchSources::Download.new(http:Http.new(response(payload.to_json, content_type:"application/json"))))
    seed, actual = source.discover_verified("Q1", imdb:"tt1000001", kind:"movie", relation:"director")
    assert_equal({"qid"=>"Q1","name"=>"Seed"},seed)
    assert_equal "tt1000002", actual.sole.fetch("imdb_id")
    assert_equal({"relation"=>"director","value_id"=>"Q99","label"=>"Public director"}, actual.sole.fetch("evidence").sole)
  end

  test "MusicBrainz and ListenBrainz transports return decoded JSON not HTTPResponse" do
    data = {"id"=>MBID,"name"=>"Public artist","genres"=>[]}
    http = Http.new(response(data.to_json))
    download = MusicResearchSources::Download.new(http:http)
    assert_equal data, download.get("https://musicbrainz.org/ws/2/artist/#{MBID}",fmt:"json",inc:"genres+artist-rels")
    assert_equal [["musicbrainz.org",443,nil]], http.connections
    assert_equal 0, http.max_retries
    artist = MusicResearchSources.new(MusicResearchSources::Download.new(http:Http.new(response(data.to_json)))).artist(MBID)
    assert_equal MBID, artist.fetch("artist_id")
    assert_equal "Public artist", artist.fetch("name")
    listen = Http.new(response({}.to_json))
    result = MusicResearchSources::Download.new(http:listen).get("https://api.listenbrainz.org/1/lb-radio/artist/#{MBID}",
      mode:"medium",max_similar_artists:5,max_recordings_per_artist:1)
    assert_equal({},result)
    assert_equal [["api.listenbrainz.org",443,nil]], listen.connections
  end

  test "bounded transport still rejects status, wrong content type, malformed JSON and oversized payload" do
    error = assert_raises(ProviderCooldown) do
      ScreenResearchSources::Download.new(http:Http.new(response("{}",status:429,retry_after:"7200"))).query("SELECT * WHERE {}")
    end
    assert_equal ["wikidata",7200], [error.group,error.seconds]
    assert_raises(ScreenResearchSources::SourceFailure) do
      ScreenResearchSources::Download.new(http:Http.new(response("{}",content_type:"text/html"))).query("SELECT * WHERE {}")
    end
    invalid_json = assert_raises(ScreenResearchSources::SourceFailure) do
      ScreenResearchSources::Download.new(http:Http.new(response("{"))).query("SELECT * WHERE {}")
    end
    assert_equal :invalid_json, invalid_json.code
    oversized = assert_raises(ScreenResearchSources::SourceFailure) do
      ScreenResearchSources::Download.new(http:Http.new(response("a"*(256*1024+1)))).query("SELECT * WHERE {}")
    end
    assert_equal :body_limit, oversized.code
    assert_raises(Unavailable) do
      MusicResearchSources::Download.new(http:Http.new(response("a"*(256*1024+1)))).get("https://musicbrainz.org/ws/2/artist/#{MBID}",fmt:"json",inc:"genres+artist-rels")
    end
  end

  test "redacted structural diagnostics distinguish non-JSON shape, missing bindings and binding cap" do
    [ [Object.new, :invalid_response_type, nil],
      [{"unexpected"=>"private source payload"}, :invalid_results_envelope, nil],
      [{"results"=>{"bindings"=>{}}}, :invalid_bindings_type, nil],
      [{"results"=>{"bindings"=>Array.new(61){ {} }}}, :bindings_limit, 61] ].each do |value, code, count|
      fake = Object.new
      fake.define_singleton_method(:query) { |_| value }
      _stdout, stderr = capture_io do
        assert_raises(ScreenResearchSources::SourceFailure) do
          ScreenResearchSources.new(fake).discover_verified("Q1",imdb:"tt1000001",kind:"movie",relation:"director")
        end
      end
      event = JSON.parse(stderr)
      assert_equal code.to_s, event.fetch("code")
      assert_equal count, event["row_count"] if count
      refute_includes stderr, "private source payload"
      refute_includes stderr, "tt1000001"
    end
  end

  private

  def response(body, content_type:"application/json", status:200, retry_after:nil)
    klass = Net::HTTPResponse::CODE_TO_OBJ.fetch(status.to_s)
    result = klass.new("1.1",status.to_s,"Fixture")
    result["content-type"] = content_type
    result["Retry-After"] = retry_after if retry_after
    result.define_singleton_method(:read_body) do |&block|
      body.bytes.each_slice(4096) { |bytes| block.call(bytes.pack("C*")) }
    end
    result
  end
end
