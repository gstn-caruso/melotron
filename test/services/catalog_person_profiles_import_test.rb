require "test_helper"
require "tmpdir"
require "base64"

class CatalogPersonProfilesImportTest < ActiveSupport::TestCase
  # A synthetic, one-pixel PNG. No actual portrait or personal data.
  PNG = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2ioAAAAASUVORK5CYII=").b
  class Client
    attr_reader :calls
    attr_accessor :license, :image_url, :wrong_identity

    def initialize
      @calls = []
      @license = "CC BY-SA 4.0"
      @image_url = "https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Example.png/480px-Example.png"
    end

    def get(url, **parameters)
      @calls << [url, parameters]
      if url.include?("www.wikidata.org")
        if parameters[:ids] == "Q123"
          { "entities" => { "Q123" => { "id" => wrong_identity ? "Q456" : "Q123", "descriptions" => { "es" => { "value" => "Directora de cine" } },
            "claims" => { "P27" => [claim({ "id" => "Q999" })], "P18" => [claim("Example.png")] } } } }
        else
          { "entities" => { "Q999" => { "id" => "Q999", "labels" => { "es" => { "value" => "País de prueba" } } } } }
        end
      else
        { "query" => { "pages" => [{ "ns" => 6, "title" => "File:Example.png", "imageinfo" => [{ "mime" => "image/png", "thumburl" => image_url,
          "extmetadata" => { "LicenseShortName" => { "value" => license }, "LicenseUrl" => { "value" => CatalogPersonProfile::LICENSES[license] }, "Artist" => { "value" => "<b>Autor de prueba</b>" } } }] }] } }
      end
    end

    def get_image(url)
      @calls << [url, :image]
      PNG
    end

    def claim(value)
      { "rank" => "normal", "mainsnak" => { "snaktype" => "value", "datavalue" => { "value" => value } } }
    end
  end

  class Raster
    def render(bytes)
      raise "wrong image" unless bytes == PNG
      "RIFFfakeWEBPfixture".b
    end
  end

  test "exact QID supplies public description citizenship and licensed local portrait with provenance" do
    Dir.mktmpdir do |root|
      identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q123")
      client = Client.new
      profile = CatalogPersonProfile.new(identity, root: Pathname.new(root))
      importer = CatalogPersonProfilesImport.new(nil, client: client, portrait: Raster.new, cache_factory: ->(_) { profile })
      assert importer.import(identity)
      data = profile.details
      assert_equal "Directora de cine", profile.description(data, locale: "es")
      assert_equal ["País de prueba"], profile.citizenships(data, locale: "es")
      assert_equal "Q999", data.dig("citizenships", "es", 0, "qid")
      assert_equal "Autor de prueba", profile.portrait.fetch("author")
      assert_equal "https://commons.wikimedia.org/wiki/File:Example.png", profile.source_url(profile.portrait)
      assert_equal "RIFFfakeWEBPfixture", profile.portrait_path.binread
      assert profile.fresh?
      assert_equal 4, client.calls.size
      assert_equal "Q123", client.calls.first.last.fetch(:ids)
      client.license = "All rights reserved"
      assert importer.import(identity)
      assert_nil profile.portrait
      assert_equal 7, client.calls.size # no download without reusable license
      client.license = "CC BY 4.0"
      client.image_url = "https://other.invalid/Example.png"
      assert importer.import(identity)
      assert_nil profile.portrait
      assert_equal 10, client.calls.size # no call to arbitrary URL
      client.wrong_identity = true
      assert_not importer.import(identity)
      assert_equal 11, client.calls.size
      assert_equal "Directora de cine", profile.description(locale: "es")
    end
  end

  test "portrait renderer rejects non raster and reencodes a small synthetic raster" do
    assert_nil CatalogPersonPortrait.new.render("<svg xmlns=\"http://www.w3.org/2000/svg\"/>")
    # The actual raster path has no network or metadata. Generate a fixture
    # with the same ffmpeg dependency present in the app image.
    Tempfile.create(["synthetic-portrait", ".png"]) do |file|
      assert system("ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "color=blue:size=16x24", "-frames:v", "1", "-threads", "1", file.path, out: File::NULL, err: File::NULL)
      bytes = CatalogPersonPortrait.new.render(File.binread(file.path))
      assert bytes&.start_with?("RIFF")
      assert_equal "WEBP", bytes.byteslice(8, 4)
    end
  end
end
