require "test_helper"
require "tmpdir"
require "base64"

class CatalogPersonProfilesImportTest < ActiveSupport::TestCase
  # A synthetic, one-pixel PNG. No actual portrait or personal data.
  PNG = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2ioAAAAASUVORK5CYII=").b
  class Client
    attr_reader :calls
    attr_accessor :license, :image_url, :wrong_identity, :fail_commons, :image_size, :image_width, :image_height, :license_url, :ended_citizenship, :malformed_claims, :portrait_claims

    def initialize
      @calls = []
      @license = "CC BY-SA 4.0"
      @image_url = "https://thumb.wikimedia.org/wikipedia/commons/thumb/7/70/Example.png/500px-Example.png"
    end

    def get(url, **parameters)
      @calls << [url, parameters]
      if url.include?("www.wikidata.org")
        if parameters[:ids] == "Q123"
          { "entities" => { "Q123" => { "id" => wrong_identity ? "Q456" : "Q123", "descriptions" => { "es" => { "value" => "Directora de cine" } },
            "claims" => (malformed_claims ? "invalid" : { "P27" => [citizenship_claim], "P18" => (portrait_claims || [claim("Example.png")]) }) } } }
        else
          { "entities" => { "Q999" => { "id" => "Q999", "labels" => { "es" => { "value" => "País de prueba" } }, "claims" => { "P297" => [{ "rank" => "normal", "mainsnak" => { "property" => "P297", "datatype" => "external-id", "snaktype" => "value", "datavalue" => { "type" => "string", "value" => "JP" } } }] } } } }
        end
      else
        raise CatalogMetadataClient::Unavailable.new("temporary", status: 503) if fail_commons
        { "query" => { "pages" => [{ "ns" => 6, "title" => "File:Example.png", "imageinfo" => [{ "mime" => "image/png", "thumburl" => image_url, "size" => image_size, "width" => image_width, "height" => image_height,
          "extmetadata" => { "LicenseShortName" => { "value" => license }, "LicenseUrl" => { "value" => license_url || CatalogPersonProfile::LICENSES[license] }, "Artist" => { "value" => "<b>Autor de prueba</b>" } } }] }] } }
      end
    end

    def get_image(url)
      @calls << [url, :image]
      PNG
    end

    def get_unscaled_image(image)
      @calls << [image.url, :unscaled]
      PNG
    end

    def citizenship_claim
      { "rank" => "normal", "qualifiers" => (ended_citizenship ? { "P582" => [] } : {}), "mainsnak" => { "property" => "P27", "datatype" => "wikibase-item", "snaktype" => "value",
        "datavalue" => { "type" => "wikibase-entityid", "value" => { "id" => "Q999", "entity-type" => "item" } } } }
    end

    def claim(value)
      { "rank" => "normal", "mainsnak" => { "snaktype" => "value", "datavalue" => { "value" => value } } }
    end
  end

  class Raster
    attr_reader :last_expected
    def render(bytes, expected: nil)
      @last_expected = expected
      raise "wrong image" unless bytes == PNG
      raise "missing size evidence" if expected && (!expected.valid? || expected.size != bytes.bytesize)
      Base64.decode64("UklGRkQAAABXRUJQVlA4IDgAAADQAgCdASoQABgAPm0skUWkIqGYBABABsSgB2AAEDYAAP75Hdv//kB//kB//kB//ID//iF3sgMAAA==").b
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
      assert_equal [{ "code" => "JP", "name" => "País de prueba" }], profile.citizenship_flags(locale: "es")
      assert_equal "labels|claims", client.calls[1].last.fetch(:props)
      assert_equal "Autor de prueba", profile.portrait.fetch("author")
      assert_equal "https://commons.wikimedia.org/wiki/File:Example.png", profile.source_url(profile.portrait)
      assert CatalogPersonPortrait.valid_webp?(profile.portrait_bytes)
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

  test "only exact Commons thumbnail tracking parameters are stripped before strict image validation and download" do
    Dir.mktmpdir do |root|
      identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q123")
      client = Client.new
      profile = CatalogPersonProfile.new(identity, root: Pathname.new(root))
      importer = CatalogPersonProfilesImport.new(nil, client: client, portrait: Raster.new, cache_factory: ->(_) { profile })
      clean = client.image_url
      query = "utm_source=commons.wikimedia.org&utm_campaign=imageinfo&utm_content=thumbnail"
      client.image_url = "#{clean}?#{query}"
      refute CommonsThumbnail.valid?(client.image_url, filename: "Example.png")
      assert importer.import(identity)
      assert profile.portrait
      assert_equal [clean, :image], client.calls.last
      marker = CatalogPersonProfile::PORTRAIT_TRACKER_RETRY_VERSION
      assert profile.store(profile.details.merge("portrait_retry_version" => marker), at: 1.day.ago)
      client.image_url = "#{clean}?#{query.split('&').reverse.join('&')}"
      assert importer.import(identity)
      assert_equal marker, profile.details.fetch("portrait_retry_version")
      assert_equal [clean, :image], client.calls.last
      invalid = [
        "#{clean}?#{query}&extra=1", "#{clean}?#{query}&utm_source=commons.wikimedia.org",
        "#{clean}?utm_source=evil&utm_campaign=imageinfo&utm_content=thumbnail",
        "#{clean}?utm_source=commons.wikimedia.org&utm_campaign=imageinfo",
        "#{clean}?#{query}#fragment", "#{clean.sub("7/70", "8/80")}?#{query}",
        "#{clean.sub("Example.png", "Other.png")}?#{query}",
        "#{clean.sub("thumb.wikimedia.org", "example.invalid")}?#{query}"
      ]
      invalid.each do |url|
        client.image_url = url
        previous = client.calls.count { |_, type| type == :image }
        assert importer.import(identity)
        assert_nil profile.portrait
        assert_equal previous, client.calls.count { |_, type| type == :image }, url
      end
    end
  end

  test "CC BY 2.0 unscaled image uses exact original URL only with bounded Commons metadata" do
    Dir.mktmpdir do |root|
      identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q123")
      client = Client.new
      profile = CatalogPersonProfile.new(identity, root: Pathname.new(root))
      raster = Raster.new
      importer = CatalogPersonProfilesImport.new(nil, client: client, portrait: raster, cache_factory: ->(_) { profile })
      clean = "https://upload.wikimedia.org/wikipedia/commons/7/70/Example.png"
      query = "utm_source=commons.wikimedia.org&utm_campaign=imageinfo&utm_content=thumbnail_unscaled"
      client.image_url = "#{clean}?#{query}"
      client.license = "CC BY 2.0"
      client.license_url = "https://creativecommons.org/licenses/by/2.0"
      client.image_size = PNG.bytesize
      client.image_width = 1
      client.image_height = 1
      refute CommonsThumbnail.valid?(clean)
      assert importer.import(identity)
      assert_equal "CC BY 2.0", profile.portrait.fetch("license")
      assert_equal [clean, :unscaled], client.calls.last
      assert_equal [clean, PNG.bytesize, 1, 1, "image/png"], [raster.last_expected.url, raster.last_expected.size, raster.last_expected.width, raster.last_expected.height, raster.last_expected.mime]
      [
        [nil, 1, 1], [CatalogPersonProfile::MAX_BYTES + 1, 1, 1], [PNG.bytesize, 4097, 1], [PNG.bytesize, 3000, 3000],
        [PNG.bytesize.to_s, 1, 1], [PNG.bytesize, nil, 1]
      ].each do |size, width, height|
        client.image_size, client.image_width, client.image_height = size, width, height
        before = client.calls.count { |_, type| type == :unscaled }
        assert importer.import(identity)
        assert_nil profile.portrait
        assert_equal before, client.calls.count { |_, type| type == :unscaled }
      end
      client.image_size, client.image_width, client.image_height = PNG.bytesize, 1, 1
      ["#{clean}?#{query}&extra=1", "#{clean}?#{query}&utm_content=thumbnail_unscaled",
        "#{clean}?#{query.sub('thumbnail_unscaled', 'thumbnail')}", "#{clean}?#{query}#fragment",
        "#{clean.sub('7/70', '7/71')}?#{query}", "#{clean.sub('Example.png', 'Other.png')}?#{query}",
        "#{clean.sub('upload.wikimedia.org', 'thumb.wikimedia.org')}?#{query}"].each do |url|
        client.image_url = url
        before = client.calls.count { |_, type| type == :unscaled }
        assert importer.import(identity)
        assert_nil profile.portrait
        assert_equal before, client.calls.count { |_, type| type == :unscaled }
      end
      client.image_url = "#{clean}?#{query}"
      client.license_url = "https://creativecommons.org/licenses/by/2.0/evil"
      assert importer.import(identity)
      assert_nil profile.portrait
    end
  end

  test "malformed provider claims cannot erase existing verified facts or retrigger portrait transfer" do
    Dir.mktmpdir do |root|
      identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q123")
      client = Client.new
      profile = CatalogPersonProfile.new(identity, root: Pathname.new(root))
      importer = CatalogPersonProfilesImport.new(nil, client: client, portrait: Raster.new, cache_factory: ->(_) { profile })
      assert importer.import(identity)
      before = profile.details.except("checked_at")
      image = profile.portrait_bytes
      client.malformed_claims = true
      assert importer.import(identity)
      assert_equal before, profile.details.except("checked_at")
      assert_equal image, profile.portrait_bytes
      assert_equal 5, client.calls.size
    end
  end

  test "malformed nested portrait claims preserve cached evidence; valid absence clears it" do
    Dir.mktmpdir do |root|
      identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q123")
      client = Client.new
      profile = CatalogPersonProfile.new(identity, root: Pathname.new(root))
      importer = CatalogPersonProfilesImport.new(nil, client: client, portrait: Raster.new, cache_factory: ->(_) { profile })
      assert importer.import(identity)
      assert profile.store(profile.details.merge("portrait_retry_version" => CatalogPersonProfile::PORTRAIT_RETRY_VERSION))
      before = profile.details.fetch("portrait")
      ["invalid", [{ "rank" => "normal", "mainsnak" => "invalid" }], [{ "rank" => "normal", "mainsnak" => { "snaktype" => "value", "datavalue" => "invalid" } }]].each do |bad|
        client.portrait_claims = bad
        assert importer.import(identity)
        assert_equal before, profile.portrait
        assert_equal CatalogPersonProfile::PORTRAIT_RETRY_VERSION, profile.details["portrait_retry_version"]
      end
      assert_equal 10, client.calls.size
      client.portrait_claims = []
      assert importer.import(identity)
      assert_nil profile.portrait
    end
  end

  test "full refresh excludes ended citizenship from country lookup and clears old labels and flags" do
    Dir.mktmpdir do |root|
      identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q123")
      client = Client.new
      profile = CatalogPersonProfile.new(identity, root: Pathname.new(root))
      importer = CatalogPersonProfilesImport.new(nil, client: client, portrait: Raster.new, cache_factory: ->(_) { profile })
      assert importer.import(identity)
      assert_equal ["País de prueba"], profile.citizenships(locale: "es")
      assert_equal 1, profile.citizenship_flags.size
      client.ended_citizenship = true
      assert importer.import(identity)
      assert_empty profile.citizenships(locale: "es")
      assert_empty profile.citizenship_flags
      assert_empty profile.details.fetch("citizenships").fetch("es", [])
      assert_equal 7, client.calls.size # no country lookup for ended citizenship
      assert profile.portrait
      assert_equal "Directora de cine", profile.description(locale: "es")
    end
  end

  test "temporary Commons failure retains biography and retries only portrait after durable delay" do
    Dir.mktmpdir do |root|
      identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q123")
      client = Client.new
      client.fail_commons = true
      profile = CatalogPersonProfile.new(identity, root: Pathname.new(root))
      importer = CatalogPersonProfilesImport.new(nil, client: client, portrait: Raster.new, cache_factory: ->(_) { profile })
      assert importer.import(identity)
      assert_equal "Directora de cine", profile.description(locale: "es")
      assert_equal ["País de prueba"], profile.citizenships(locale: "es")
      assert_nil profile.portrait
      assert profile.fresh?
      assert_equal 3, client.calls.size
      assert_equal "Example.png", profile.details.fetch("portrait_file")
      travel 1.day + 1.second do
        refute profile.fresh?
        client.fail_commons = false
        assert importer.import(identity)
        assert_equal 5, client.calls.size
        assert_match(/commons\.wikimedia/, client.calls[3].first)
        assert profile.portrait
        assert profile.fresh?
        assert_nil profile.details["portrait_retry_at"]
      end
    end
  end

  test "cache rejects direct and ancestor symlinks, hardlinks, mismatched digest and malformed nested profile" do
    Dir.mktmpdir do |root|
      root = Pathname.new(root)
      identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q123")
      inside = root.join("cache")
      outside = root.join("out")
      outside.mkpath
      profile = CatalogPersonProfile.new(identity, root: inside)
      bytes = Raster.new.render(PNG)
      data = { "descriptions" => { "es" => "Directora" }, "citizenships" => {}, "portrait" => { "author" => "Autor", "license" => "CC BY 4.0", "file" => "Photo.png" } }
      assert profile.store(data, image: bytes)
      photo = profile.portrait
      file = inside.join(identity.id, "#{photo.fetch('digest')}.webp")
      manifest = inside.join(identity.id, "profile.json")
      original = manifest.read
      external_file = outside.join("image.webp")
      external_file.binwrite(bytes)
      file.unlink
      File.symlink(external_file, file)
      assert_nil profile.portrait_bytes
      file.unlink
      File.link(external_file, file)
      assert_nil profile.portrait_bytes
      file.unlink
      file.binwrite(bytes.dup.tap { |value| value.setbyte(-2, value.getbyte(-2) ^ 1) })
      assert_nil profile.portrait_bytes
      manifest.unlink
      external_manifest = outside.join("profile.json")
      external_manifest.write(original)
      File.symlink(external_manifest, manifest)
      assert_empty profile.details
      assert profile.store(data.except("portrait"))
      assert_equal original, external_manifest.read # atomic replacement, not write through
      manifest.write(JSON.parse(original).merge("descriptions" => "not a hash").to_json)
      assert_empty profile.details
      manifest.write(JSON.parse(original).merge("citizenships" => { "es" => ["not a country"] }).to_json)
      assert_empty profile.details
      manifest.write(JSON.parse(original).merge("portrait" => { "digest" => "a" * 64 }).to_json)
      assert_empty profile.details
      FileUtils.rm_rf(inside.join(identity.id))
      File.symlink(outside, inside.join(identity.id))
      assert_empty profile.details
      refute profile.store(data, image: bytes)
      assert_equal original, external_manifest.read
      aliased_root = root.join("alias")
      File.symlink(inside, aliased_root)
      alias_profile = CatalogPersonProfile.new(identity, root: aliased_root)
      assert_empty alias_profile.details
      refute alias_profile.store(data, image: bytes)
      assert_equal ["image.webp", "profile.json"], outside.children.map { |child| child.basename.to_s }.sort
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
  test "unscaled raster decoder validates actual input magic and exact raw geometry against the Commons descriptor" do
    Tempfile.create(["unscaled-actual", ".png"]) do |file|
      assert system("ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "color=blue:size=16x24", "-frames:v", "1", "-threads", "1", file.path, out: File::NULL, err: File::NULL)
      bytes = File.binread(file.path)
      descriptor = CommonsUnscaledImage.from_imageinfo({ "thumburl" => "https://upload.wikimedia.org/wikipedia/commons/7/70/Example.png",
        "mime" => "image/png", "size" => bytes.bytesize, "width" => 16, "height" => 24 }, filename: "Example.png")
      renderer = CatalogPersonPortrait.new
      assert CatalogPersonPortrait.valid_webp?(renderer.render(bytes, expected: descriptor))
      assert_nil renderer.render(bytes, expected: descriptor.with(mime: "image/jpeg"))
      assert_nil renderer.render(bytes, expected: descriptor.with(width: 24, height: 16))
      assert_nil renderer.render(bytes, expected: descriptor.with(width: 18))
      assert_nil renderer.render(bytes, expected: descriptor.with(size: bytes.bytesize + 1))
      assert CatalogPersonPortrait.valid_webp?(renderer.render(bytes))
    end
  end

end
