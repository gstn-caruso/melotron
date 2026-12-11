class RefreshMediaMetadataJob < ApplicationJob
  def perform(source_key)
    source = MediaSource.new
    MediaProbe.new(source).refresh if source.key == source_key
  end
end
