# Serial per source to avoid parallel decoding after large imports.
class PrepareVideoPreviewJob < ApplicationJob
  queue_with_priority 20
  limits_concurrency key: ->(source_key, _id, _revision) { source_key }, duration: 2.minutes, on_conflict: :block

  def perform(source_key, id, revision)
    source = MediaSource.new
    return unless source.key == source_key

    entry = MediaItem.in_source(source).find_by(id: id, kind: MediaItem::VIDEO_KINDS)
    return unless entry && VideoPreviewRequests.revision(entry) == revision

    extra = ExtraVideo.new(entry).extra?
    return unless VideoPreviewArtwork.new(entry, source: source, extra: extra).frame_needed?

    MediaFiles.new(entry, source).prewarm_extra_thumbnail
  end
end
