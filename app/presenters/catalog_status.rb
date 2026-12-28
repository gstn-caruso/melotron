class CatalogStatus
  attr_reader :version, :last_added_at

  def initialize(source:, version: ReleaseVersion.current)
    @version = version
    # Retain the newest first incorporation even after a file disappears.
    # The index keeps unavailable items to preserve their identity and activity.
    @last_added_at = MediaItem.where(source_key: source.key).maximum(:created_at) if source.configured?
  end
end
