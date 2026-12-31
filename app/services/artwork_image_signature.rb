# A bounded magic-byte check, not a decoder. Never opens a special file or
# follows a substituted cache symlink; indexed artwork is resolved by MediaSource.
module ArtworkImageSignature
  def self.valid?(path)
    return false unless path

    File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
      return false unless file.stat.file?

      header = file.binmode.read(12)
      header.present? && (header.start_with?("\x89PNG\r\n\x1A\n".b, "\xFF\xD8\xFF".b) ||
        (header.start_with?("RIFF") && header.byteslice(8, 4) == "WEBP"))
    end
  rescue SystemCallError, IOError
    false
  end
end
