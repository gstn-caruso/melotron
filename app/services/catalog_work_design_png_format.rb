require "zlib"
require "set"

# Validate only the bounded RGB/RGBA PNG emitted by our own local renderer.
# No third-party image loader, shell invocation or network input. The stream
# must contain complete CRC-protected chunks and exactly the expected rows.
class CatalogWorkDesignPngFormat
  MAX_BYTES = 2 * 1024 * 1024
  HEADER = "\x89PNG\r\n\x1a\n".b.freeze
  DIMENSIONS = { "movie" => [600, 900], "series" => [600, 900], "saga" => [600, 900],
    "album" => [800, 800], "video" => [960, 540], "concert" => [960, 540] }.freeze
  ANCILLARY_LENGTHS = { "pHYs" => 9, "sRGB" => 1, "gAMA" => 4, "cHRM" => 32 }.freeze
  MAX_CHUNKS = 1024

  def self.valid?(bytes, kind:)
    dimensions = DIMENSIONS[kind]
    return false unless dimensions && bytes.is_a?(String) && bytes.bytesize.between?(57, MAX_BYTES) && bytes.start_with?(HEADER)

    offset = HEADER.bytesize
    channels = nil
    compressed = "".b
    ancillary = Set.new
    MAX_CHUNKS.times do
      return false if offset + 12 > bytes.bytesize
      length = bytes.byteslice(offset, 4).unpack1("N")
      type = bytes.byteslice(offset + 4, 4)
      return false if length > MAX_BYTES || offset + 12 + length > bytes.bytesize
      data = bytes.byteslice(offset + 8, length)
      crc = bytes.byteslice(offset + 8 + length, 4).unpack1("N")
      return false unless crc == Zlib.crc32(data, Zlib.crc32(type))
      offset += 12 + length

      case type
      when "IHDR"
        return false unless channels.nil? && ancillary.empty? && offset == 33 && length == 13
        width, height, depth, color, compression, filter, interlace = data.unpack("NNC5")
        return false unless [width, height] == dimensions && depth == 8 && [2, 6].include?(color) && [compression, filter, interlace] == [0, 0, 0]
        channels = color == 6 ? 4 : 3
      when "IDAT"
        return false unless channels && length.positive?
        compressed << data
      when "IEND"
        return false unless channels && compressed.present? && length.zero? && offset == bytes.bytesize
        return valid_rows?(compressed, dimensions, channels)
      else
        # Known fixed-length color/geometry hints only, before image data.
        return false unless channels && compressed.empty? && ANCILLARY_LENGTHS[type] == length && ancillary.add?(type)
      end
    end
    false
  rescue Zlib::Error, ArgumentError
    false
  end

  def self.valid_rows?(compressed, dimensions, channels)
    width, height = dimensions
    row_size = width * channels + 1
    expected = row_size * height
    inflater = Zlib::Inflate.new
    count = 0
    inflater.inflate(compressed) do |decoded|
      next_count = count + decoded.bytesize
      return false if next_count > expected
      # Every scanline starts with one of the PNG filter types 0..4. Check
      # directly on bounded output chunks instead of retaining inflated bytes.
      ((-count) % row_size...decoded.bytesize).step(row_size) do |position|
        return false unless decoded.getbyte(position).between?(0, 4)
      end
      count = next_count
    end
    inflater.finished? && inflater.total_in == compressed.bytesize && count == expected
  ensure
    inflater&.close
  end
  private_class_method :valid_rows?
end
