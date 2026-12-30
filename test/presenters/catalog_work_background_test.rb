require "test_helper"

class CatalogWorkBackgroundTest < ActiveSupport::TestCase
  Style = Data.define(:template, :palette)

  test "no design preserves the default catalogue theme" do
    assert_equal %w[catalog-work-background movie-intro movie-theme--drama],
      CatalogWorkBackground.new(theme: "drama").classes
  end

  test "verified scene and palette map only through bounded classes" do
    %w[dusk ocean forest amber mono burgundy].each do |palette|
      assert_equal ["catalog-work-background", "movie-intro", "movie-theme--drama", "movie-scene--feudal-japan", "movie-palette--#{palette}"],
        CatalogWorkBackground.new(theme: "drama", style: Style.new("feudal_japan", palette)).classes
    end
  end

  test "saga uses the same visual component" do
    assert_equal %w[catalog-work-background saga-intro movie-theme--neutral], CatalogWorkBackground.new(theme: "neutral", kind: :saga).classes
  end

  test "an invalid scene or palette is rejected together" do
    [Style.new("feudal_japan", "url(evil)"), Style.new("unknown", "mono"), Style.new(nil, "mono")].each do |style|
      assert_equal %w[catalog-work-background movie-intro movie-theme--drama],
        CatalogWorkBackground.new(theme: "drama", style: style).classes
    end
  end
end
