class RefreshMediaMetadataJob < ApplicationJob
  def perform(source_key)
    source = MediaSource.new
    return unless source.key == source_key

    LibraryRefresh.new(source).refresh_audio
  end
end
