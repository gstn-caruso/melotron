class PrepareMediaJob < ApplicationJob
  def perform(media_item_id)
    source = MediaSource.new
    item = MediaItem.in_source(source).find_by(id: media_item_id)
    MediaFiles.new(item, source).prepare if item
  end
end
