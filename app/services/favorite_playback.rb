class FavoritePlayback
  attr_reader :tab, :folder, :next_item

  def initialize(item:, profile:, source:, items:, collections:, folders:, requested_tab:, requested_folder:)
    @tab = requested_tab.presence_in(FavoriteCatalog::KINDS.keys)
    @active = requested_tab == "1" || @tab.present?
    return unless active?

    @folder = requested_folder.presence_in(folders) if tab
    if folder
      items = items.where(category: folder)
      collections = collections.where(category: folder)
    end
    catalog = FavoriteCatalog.new(profile: profile, source: source, items: items, collections: collections)
    @next_item = items.find_by(id: PlaybackQueue.new(catalog.playback_ids(tab)).next_after(item))
  end

  def active?
    @active
  end
end
