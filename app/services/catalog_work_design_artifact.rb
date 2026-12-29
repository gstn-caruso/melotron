require "digest"
require "fileutils"
require "tempfile"

class CatalogWorkDesignArtifact
  class Invalid < StandardError; end
  MAX_BYTES = 8.megabytes
  PNG_HEADER = "\x89PNG\r\n\x1A\n".b.freeze

  def initialize(root: Rails.root.join("storage", "catalog-work-design"))
    @root = Pathname(root)
  end

  def store(artifact)
    bytes = artifact.bytes
    unless artifact.content_type == "image/png" && bytes.is_a?(String) && bytes.bytesize.between?(24, MAX_BYTES) &&
      bytes.start_with?(PNG_HEADER) && bytes.byteslice(12, 4) == "IHDR" &&
      bytes.byteslice(16, 8).unpack("NN") == [artifact.width, artifact.height] &&
      [artifact.width, artifact.height].all? { |dimension| dimension.is_a?(Integer) && dimension.between?(1, 1600) }
      raise Invalid
    end
    digest = Digest::SHA256.hexdigest(bytes)
    FileUtils.mkdir_p(@root, mode: 0o700)
    Tempfile.create(["cover-", ".png"], @root) do |file|
      file.binmode
      file.write(bytes)
      file.flush
      file.fsync
      File.rename(file.path, @root.join("#{digest}.png"))
    end
    digest
  rescue SystemCallError, IOError
    raise Invalid
  end

  def path(digest)
    return unless digest.is_a?(String) && digest.match?(/\A[0-9a-f]{64}\z/)
    candidate = @root.join("#{digest}.png")
    candidate if File.file?(candidate) && !File.symlink?(candidate) && File.size(candidate).between?(24, MAX_BYTES) &&
      Digest::SHA256.file(candidate).hexdigest == digest
  rescue SystemCallError, IOError
    nil
  end
end
