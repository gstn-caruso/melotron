# A playable catalogue entry exposes its physical support and format.
# Audio/video capabilities are supplied by the concrete kind of work.
module Reproducible
  def media_file = MediaFile.of(self)
  def extension = MediaFile.extension_for(relative_path)
end
