require "zlib"

# A complete, valid, deterministic raster. No provider, filesystem or FFmpeg
# dependency. Covers contain an actual filtered PNG scanline for every row.
module CatalogWorkDesignPng
  def self.chunk(type, data)
    [data.bytesize].pack("N") + type + data + [Zlib.crc32(type + data)].pack("N")
  end

  def self.bytes(width = 600, height = 900)
    header = [width, height, 8, 6, 0, 0, 0].pack("NNC5")
    scanline = "\0".b * (1 + width * 4)
    "\x89PNG\r\n\x1a\n".b + chunk("IHDR", header) + chunk("IDAT", Zlib::Deflate.deflate(scanline * height)) + chunk("IEND", "".b)
  end
end
