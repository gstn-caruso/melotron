require "digest"
require "fileutils"
require "tempfile"

class CatalogWorkDesignArtifact
  class Invalid < StandardError; end
  MAX_BYTES = CatalogWorkDesignPngFormat::MAX_BYTES

  def initialize(root: Rails.root.join("storage", "catalog-work-design"))
    @root = Pathname(root)
  end

  def store(artifact, kind:)
    bytes = artifact.bytes
    unless artifact.content_type == "image/png" && [artifact.width, artifact.height] == CatalogWorkDesignPngFormat::DIMENSIONS[kind] &&
      CatalogWorkDesignPngFormat.valid?(bytes, kind: kind)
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

  def path(digest, kind:)
    return unless digest.is_a?(String) && digest.match?(/\A[0-9a-f]{64}\z/)
    candidate = @root.join("#{digest}.png")
    return unless File.file?(candidate) && !File.symlink?(candidate)
    bytes = File.binread(candidate, MAX_BYTES + 1)
    candidate if Digest::SHA256.hexdigest(bytes) == digest && CatalogWorkDesignPngFormat.valid?(bytes, kind: kind)
  rescue SystemCallError, IOError
    nil
  end
end
