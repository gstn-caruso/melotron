require "test_helper"

class CatalogPersonBiographyImportTest < ActiveSupport::TestCase
  class Client
    attr_reader :calls
    attr_accessor :page_qid, :extract
    def initialize
      @calls = []
      @page_qid = "Q123"
      @extract = "La persona dirigió obras independientes durante su primera etapa en el cine. Con sus películas posteriores exploró el conflicto entre tradición y modernidad."
    end
    def available?(_) = true
    def get(url, **parameters)
      @calls << [url, parameters]
      if url.include?("wikidata.org")
        { "entities" => { "Q123" => { "id" => "Q123", "sitelinks" => { "eswiki" => { "site" => "eswiki", "title" => "Persona fixture" } } } } }
      else
        { "query" => { "pages" => [{ "ns" => 0, "title" => "Persona fixture", "lastrevid" => 123456, "pageprops" => { "wikibase_item" => page_qid }, "extract" => extract }] } }
      end
    end
  end

  test "exact public sitelink and page identity select complete bounded excerpt with revision" do
    client = Client.new
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q123")
    biography = CatalogPersonBiographyImport.new(client).for(identity).extracts.fetch("es")
    assert_equal client.extract, biography.fetch("text")
    assert_equal client.extract.split(". ").first + ".", biography.fetch("card")
    assert_equal 123456, biography.fetch("revision")
    assert_equal "Q123", client.calls.first.last.fetch(:ids)
    assert_equal "sitelinks", client.calls.first.last.fetch(:props)
    assert_equal "https://es.wikipedia.org/w/api.php", client.calls.last.first
    assert_equal "Persona fixture", client.calls.last.last.fetch(:titles)
    client.page_qid = "Q456"
    assert_empty CatalogPersonBiographyImport.new(client).for(identity).extracts
    client.page_qid = "Q123"
    client.extract = "x" * 500 + "."
    assert_empty CatalogPersonBiographyImport.new(client).for(identity).extracts
  end
  test "abbreviations do not truncate a sentence into a false fragment" do
    client = Client.new
    client.extract = "Viajó a EE. UU. y dirigió obras independientes durante una etapa extensa de su carrera. Sus películas posteriores exploraron el conflicto entre tradición y modernidad."
    identity = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => "Q123")
    result = CatalogPersonBiographyImport.new(client).for(identity)
    assert result.complete
    assert_equal client.extract, result.extracts.fetch("es").fetch("text")
    assert_match(/EE\. UU\. y dirigió/, result.extracts.fetch("es").fetch("card"))
  end

end
