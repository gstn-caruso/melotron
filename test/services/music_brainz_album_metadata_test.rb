require "test_helper"

class MusicBrainzAlbumMetadataTest < ActiveSupport::TestCase
  GROUP = "10000000-0000-4000-8000-000000000001"
  RELEASE = "10000000-0000-4000-8000-000000000002"
  OTHER = "10000000-0000-4000-8000-000000000003"
  Artist = Struct.new(:title, :artist, :year, :kind)

  class PublicCatalog
    attr_reader :calls
    def initialize(releases)
      @calls = []
      @releases = releases
    end
    def get(url, **options)
      path = url.delete_prefix(MusicBrainzCatalogMetadata::ENDPOINT + "/")
      @calls << path
      group = { "id"=>GROUP,"title"=>"Disco","first-release-date"=>"1994","artist-credit"=>[{"name"=>"Banda"}] }
      case path
      when "release-group/"
        # Search results identify the group; they need not include full credits/genres.
        { "release-groups"=>[group] }
      when "release-group/#{GROUP}"
        group.merge("releases"=>@releases,"genres"=>[{"name"=>"Metal","count"=>2}])
      when "release/#{RELEASE}"
        {"id"=>RELEASE,"release-group"=>{"id"=>GROUP},"artist-credit"=>[{"name"=>"Banda"}],
         "relations"=>[{"type"=>"instrument","artist"=>{"name"=>"Músico"},"attributes"=>["guitarra"]}],
         "genres"=>[{"name"=>"Thrash metal","count"=>1}]}
      else raise "Unexpected public lookup #{path}"
      end
    end
  end

  test "exact group lookup gets missing search metadata and uniquely identified official edition credits" do
    client = PublicCatalog.new([{"id"=>RELEASE,"status"=>"Official"}])
    provider = provider_for(client)
    album = Artist.new("Disco","Banda",1994,"album")
    group = provider.album_groups([album],{album=>{}},strict:true).fetch(album)
    result = provider.details(album,{},group:group)
    assert_equal ["Metal","Thrash metal"],result.fetch("genres")
    assert_equal [{"name"=>"Músico","role"=>"guitarra"}],result.dig("credits","performer")
    assert_equal "https://musicbrainz.org/release/#{RELEASE}",result.fetch("url")
    assert_equal GROUP,result.fetch("release_group_id")
    assert_equal ["release-group/","release-group/#{GROUP}","release/#{RELEASE}"],client.calls
  end

  test "multiple official editions retain group evidence rather than arbitrarily selecting edition credits" do
    client = PublicCatalog.new([{"id"=>RELEASE,"status"=>"Official"},{"id"=>OTHER,"status"=>"Official"}])
    provider = provider_for(client)
    album = Artist.new("Disco","Banda",1994,"album")
    group = provider.album_groups([album],{album=>{}},strict:true).fetch(album)
    result = provider.details(album,{},group:group)
    assert_equal ["Metal"],result.fetch("genres")
    assert_nil result.dig("credits","performer")
    assert_equal "https://musicbrainz.org/release-group/#{GROUP}",result.fetch("url")
    assert_equal ["release-group/","release-group/#{GROUP}"],client.calls
  end

  private

  def provider_for(client)
    MusicBrainzCatalogMetadata.new(client).tap { |provider| provider.define_singleton_method(:sleep) { |_| } }
  end
end
