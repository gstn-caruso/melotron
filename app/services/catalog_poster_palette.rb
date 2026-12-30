# Coarse color vocabulary shared with the existing graphic design palettes.
# Input is one already-decoded 16×16 RGB image, never a file, URL or media path.
# This draft has no runtime caller; visual template selection is separate.
class CatalogPosterPalette
  class Invalid < StandardError; end

  VERSION = 1
  SIDE = 16
  PIXELS = SIDE * SIDE
  SAMPLE_BYTES = PIXELS * 3
  MIN_CHROMA = 30
  MIN_COLORED_PIXELS = PIXELS / 10

  def initialize(rgb)
    raise Invalid unless rgb.is_a?(String) && rgb.bytesize == SAMPLE_BYTES

    @rgb = rgb.b.freeze
  end

  def name
    counts = Hash.new(0)
    @rgb.bytes.each_slice(3) do |red, green, blue|
      hue = hue_of(red, green, blue)
      counts[color_family(hue)] += 1 if hue
    end
    return "mono" if counts.values.sum < MIN_COLORED_PIXELS

    counts.max_by { |family, count| [count, family] }.first
  end

  private

  def hue_of(red, green, blue)
    minimum, maximum = [red, green, blue].minmax
    delta = maximum - minimum
    return if delta < MIN_CHROMA

    hue = if maximum == red
      (green - blue).fdiv(delta)
    elsif maximum == green
      (blue - red).fdiv(delta) + 2
    else
      (red - green).fdiv(delta) + 4
    end
    (hue * 60) % 360
  end

  def color_family(hue)
    case hue
    when 20...76 then "amber"
    when 76...166 then "forest"
    when 166...256 then "ocean"
    when 256...330 then "dusk"
    else "burgundy"
    end
  end
end
