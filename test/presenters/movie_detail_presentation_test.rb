require "test_helper"

class MovieDetailPresentationTest < ActiveSupport::TestCase
  test "duration is consistent in the header and facts with no redundant zero units" do
    item=Struct.new(:display_year,:file_metadata).new(2024,nil)
    I18n.with_locale(:es) do
      {114=>"1 h 54 min",120=>"2 h",45=>"45 min",60=>"1 h",1=>"1 min"}.each do |runtime,expected|
        presentation=MovieDetailPresentation.new(item,details:nil,imdb_metadata:{"runtime_minutes"=>runtime})
        assert_equal "2024 · #{expected}", presentation.metadata
        assert_equal expected, presentation.imdb_facts.fetch("runtime")
      end
      absent=MovieDetailPresentation.new(item,details:nil,imdb_metadata:{"runtime_minutes"=>0})
      assert_equal "2024", absent.metadata
      refute absent.imdb_facts.key?("runtime")
    end
  end
end
