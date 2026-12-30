require "digest"
require "tempfile"
require "timeout"

# Work only with the same original cached poster used by the movie page.
# No NAS video extraction, provider requests or new artifact generation.
class CatalogPosterArtwork
  MAX_BYTES = ManualArtwork::MAX_BYTES
  MAX_DIMENSION = ManualArtwork::MAX_DIMENSION
  MAX_PIXELS = ManualArtwork::MAX_PIXELS

  def initialize(decoder: Thumbnail.new)
    @decoder = decoder
  end

  def fingerprint(entry)
    artwork = read(entry)
    if artwork
      reference, bytes = artwork
      { "reference" => reference, "digest" => Digest::SHA256.hexdigest(bytes) }
    end
  end

  def snapshot(entry, previous: nil)
    artwork = read(entry)
    return unless artwork
    reference, bytes = artwork
    digest = Digest::SHA256.hexdigest(bytes)
    identity = CatalogWorkDesignInput.new(entry, locale: :es).poster_identity(reference)
    return unless identity

    input = CatalogWorkDesignInput.new(entry, locale: :es, poster_snapshot: previous)
    return input.poster_snapshot if input.poster_snapshot && previous["digest"] == digest && previous["reference"] == reference

    pixels = @decoder.call(bytes, format(bytes))
    palette = CatalogPosterPalette.new(pixels).name
    fresh = reload_work(entry)
    return unless fresh && fingerprint(fresh) == { "reference" => reference, "digest" => digest } &&
      CatalogWorkDesignInput.new(entry, locale: :es).poster_identity(reference) == identity

    { "digest" => digest, "identity" => identity, "palette" => palette, "reference" => reference, "version" => CatalogPosterPalette::VERSION }
  rescue CatalogPosterPalette::Invalid, SystemCallError, IOError
    nil
  end

  private

  def reload_work(entry)
    entry.respond_to?(:reload_current_catalog_entry) ? entry.reload_current_catalog_entry : entry.reload
  rescue ActiveRecord::RecordNotFound
    nil
  end

  def poster_entry(entry)
    if entry.is_a?(CatalogSaga)
      return unless entry.qualified?
      member = entry.cover_member
      return unless member && (!entry.manual_cover_reference.present? || entry.manual_cover_reference == member.reference)
      member.entry
    else
      entry
    end
  end

  def read(work)
    entry = poster_entry(work)
    return unless entry && entry.kind.in?(%w[movie series]) && entry.available? && entry.source_key == work.source_key

    # A missing explicit manual override does not certify another artwork.
    path = ManualArtwork.path(entry)
    # Saga artwork routes prioritize an indexed sidecar. A separate
    # commercial cache does not prove that the sidecar has the same pixels.
    return if work.is_a?(CatalogSaga) && entry.artwork_path.present? && !path
    path ||= CommercialPosters.path(entry) unless entry.manual_metadata.key?("artwork")
    return unless path

    File.open(path, File::RDONLY | File::NOFOLLOW) do |file|
      return unless file.stat.file? && file.stat.size.between?(12, MAX_BYTES)

      bytes = file.read(MAX_BYTES + 1)
      [CatalogWorkDesignInput.reference(entry), bytes] if bytes && bytes.bytesize <= MAX_BYTES && format(bytes)
    end
  rescue SystemCallError, IOError
    nil
  end

  def format(bytes)
    return "jpeg_pipe" if bytes.start_with?("\xFF\xD8\xFF".b)
    return "png_pipe" if bytes.start_with?("\x89PNG\r\n\x1A\n".b)
    "webp_pipe" if bytes.start_with?("RIFF") && bytes.byteslice(8, 4) == "WEBP"
  end

  class Thumbnail
    def call(bytes, format)
      Tempfile.create("poster-input") do |input|
        input.binmode
        input.write(bytes)
        input.flush
        return unless dimensions_ok?(input.path, format)

        Tempfile.create("poster-rgb") do |output|
          command = ["ffmpeg", "-nostdin", "-v", "error", "-protocol_whitelist", "file",
            "-max_alloc", "67108864", "-threads", "1", "-f", format, "-i", input.path,
            "-map_metadata", "-1", "-frames:v", "1", "-filter_threads", "1", "-vf", "scale=16:16",
            "-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1"]
          return unless run(command, output, CatalogPosterPalette::SAMPLE_BYTES)
          output.rewind
          output.read(CatalogPosterPalette::SAMPLE_BYTES + 1)
        end
      end
    rescue SystemCallError, IOError
      nil
    end

    private

    def dimensions_ok?(path, format)
      Tempfile.create("poster-probe") do |output|
        command = ["ffprobe", "-v", "error", "-protocol_whitelist", "file", "-max_alloc", "67108864",
          "-f", format, "-select_streams", "v:0", "-show_entries", "stream=width,height", "-of", "csv=p=0", path]
        return false unless run(command, output, 128)

        output.rewind
        match = /\A(\d+),(\d+)\s*\z/.match(output.read(129))
        return false unless match
        width, height = match.captures.map(&:to_i)
        width.between?(1, MAX_DIMENSION) && height.between?(1, MAX_DIMENSION) && width * height <= MAX_PIXELS
      end
    end

    def run(command, output, max_bytes)
      pid = Process.spawn(*command, out: output, err: File::NULL, pgroup: true, rlimit_fsize: max_bytes)
      _, status = Timeout.timeout(12) { Process.wait2(pid) }
      status.success? && output.size <= max_bytes
    rescue Timeout::Error
      Process.kill("KILL", -pid) rescue nil
      Process.wait(pid) rescue nil
      false
    end
  end
end
