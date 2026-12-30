require "test_helper"

class CatalogPosterPaletteTest < ActiveSupport::TestCase
  def samples(rgb, count = 256)
    rgb.pack("C*") * count
  end

  test "recognizes coarse poster palette from a bounded RGB thumbnail" do
    {
      [188, 53, 37] => "burgundy",
      [180, 130, 35] => "amber",
      [52, 150, 74] => "forest",
      [38, 100, 180] => "ocean",
      [131, 58, 171] => "dusk",
      [170, 163, 159] => "mono"
    }.each do |color, palette|
      assert_equal palette, CatalogPosterPalette.new(samples(color)).name
      assert_includes CatalogCoverRenderer::PALETTES.keys, palette
    end
  end

  test "neutral posters stay monochrome even with a tiny colored stamp" do
    pixels = samples([220, 220, 220], 248) + samples([240, 30, 30], 8)
    assert_equal "mono", CatalogPosterPalette.new(pixels).name
  end

  test "area of color predominates and white margins are neutral" do
    pixels = samples([220, 220, 220], 64) + samples([50, 80, 170], 128) + samples([240, 30, 30], 64)
    assert_equal "ocean", CatalogPosterPalette.new(pixels).name
  end

  test "rejects malformed or unbounded pixel buffers instead of selecting arbitrary style" do
    [nil, "", samples([10, 20, 30], 257), samples([10, 20, 30], 255)].each do |value|
      assert_raises(CatalogPosterPalette::Invalid) { CatalogPosterPalette.new(value) }
    end
  end
end
