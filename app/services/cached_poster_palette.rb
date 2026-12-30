require "digest"
require "fileutils"
require "tempfile"

# A local cache derived from the same existing manual/commercial poster as the
# screen detail. Rendering only reads the small palette artifact and stats the
# cached poster. Decoding is a separate maintenance operation, never a GET.
class CachedPosterPalette
  def self.enabled? = ENV["MELOTRON_POSTER_PALETTE_ENABLED"] == "1"

  def initialize(entry, decoder: CatalogPosterArtwork::Thumbnail.new)
    @entry, @decoder = entry, decoder
  end

  def palette
    current = fingerprint
    return unless current

    data = JSON.parse(File.binread(destination, 1024))
    return unless data.is_a?(Hash) && data.keys.sort == %w[fingerprint palette]

    name = data["palette"]
    name if data["fingerprint"] == current && CatalogWorkBackground::PALETTES.include?(name)
  rescue JSON::ParserError, SystemCallError, IOError
    nil
  end

  def available? = fingerprint.present?

  def prepare
    existing = palette
    return existing if existing

    current = fingerprint
    return unless current
    bytes = File.open(poster, File::RDONLY | File::NOFOLLOW) { |file| file.read(ManualArtwork::MAX_BYTES + 1) }
    return unless bytes && bytes.bytesize.between?(12, ManualArtwork::MAX_BYTES)
    format = image_format(bytes)
    return unless format

    name = CatalogPosterPalette.new(@decoder.call(bytes, format)).name
    return unless fingerprint == current

    FileUtils.mkdir_p(destination.dirname)
    Tempfile.create(["palette-", ".json"], destination.dirname) do |file|
      file.write(JSON.generate("fingerprint" => current, "palette" => name))
      file.flush
      File.rename(file.path, destination)
    end
    name
  rescue CatalogPosterPalette::Invalid, SystemCallError, IOError
    nil
  end

  private

  def poster
    return unless @entry.available? && %w[movie series].include?(@entry.kind)

    manual = ManualArtwork.path(@entry)
    return manual if manual
    # Don't use the commercial art when the actual image is a sidecar.
    return if @entry.artwork_path.present? || @entry.manual_metadata.key?("artwork")

    CommercialPosters.path(@entry)
  end

  def fingerprint
    path = poster
    return unless path
    stat = File.lstat(path)
    return unless stat.file? && stat.size.between?(12, ManualArtwork::MAX_BYTES)

    Digest::SHA256.hexdigest([@entry.catalog_identity, @entry.manual_metadata["artwork"], path.to_s,
      stat.ino, stat.size, stat.mtime.to_i, stat.mtime.nsec, CatalogPosterPalette::VERSION].to_json)
  rescue SystemCallError
    nil
  end

  def destination
    Rails.root.join("storage", "poster-palettes", @entry.source_key,
      "#{CatalogWorkDesignInput.reference(@entry).tr(':', '-')}.json")
  end

  def image_format(bytes)
    return "jpeg_pipe" if bytes.start_with?("\xFF\xD8\xFF".b)
    return "png_pipe" if bytes.start_with?("\x89PNG\r\n\x1A\n".b)
    "webp_pipe" if bytes.start_with?("RIFF") && bytes.byteslice(8, 4) == "WEBP"
  end
end
