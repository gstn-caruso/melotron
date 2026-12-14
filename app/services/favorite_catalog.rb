class FavoriteCatalog
  KINDS = { "movies" => %w[movie], "series" => %w[series episode], "music" => %w[album track],
    "concerts" => %w[video], "videos" => %w[video] }.freeze

  def self.evict(profile_id)
    Rails.cache.delete_matched(/\Afavorites\/#{profile_id}\//)
  end

  def initialize(profile:, source:, items:, collections:)
    @profile = profile
    @items = items
    @collections = collections
    @entries_by_tab = {}
    @source_key = source.key
    # Capture the version before reading any entries that the playlist may reuse.
    scan_token = LibraryIndex.where(source_key: @source_key).pick(:scan_token)
    @cache_version = [scan_token, profile.favorites_revision].join("/")
  end

  def activities
    @activities ||= @profile.media_activities.where(favorite: true, media_item_id: @items.select(:id))
      .includes(media_item: :media_collection).index_by(&:media_item_id)
  end

  def entries(tab = nil)
    @entries_by_tab[tab] ||= begin
      favorites = @collections.where(id: @profile.collection_favorites.select(:media_collection_id)).to_a
      entries = favorites + activities.values.map(&:media_item)
      entries = entries.select { |entry| in_tab?(entry, tab) } if tab
      entries += favorite_concerts if tab.nil? || tab == "concerts"
      entries.sort_by do |entry|
        title = MediaText.normalize(entry.title)
        entry.is_a?(ConcertCatalog::Concert) ? [title, "concert", entry.first_video.id] : [title, entry.kind, entry.id]
      end
    end
  end

  def playback_ids(tab = nil)
    scope = ActiveSupport::Digest.hexdigest([@items.to_sql, @collections.to_sql].to_json)
    key = ["favorites", @profile.id, @source_key, scope, tab || "all"]
    Rails.cache.fetch(key, version: @cache_version, expires_in: 5.minutes) { build_playback_ids(tab) }
  end

  private

  def build_playback_ids(tab)
    selected_entries = entries(tab)
    collection_ids = selected_entries.grep(MediaCollection).map(&:id).to_set
    concert_video_ids = selected_entries.grep(ConcertCatalog::Concert).flat_map(&:video_ids).to_set
    members = @items.where(media_collection_id: collection_ids).in_playback_order
      .pluck(:media_collection_id, :id).group_by(&:first)

    selected_entries.flat_map do |entry|
      case entry
      when MediaCollection
        members.fetch(entry.id, []).map(&:last)
      when ConcertCatalog::Concert
        entry.video_ids
      else
        [entry.id] unless collection_ids.include?(entry.media_collection_id) || concert_video_ids.include?(entry.id)
      end
    end.compact
  end

  def in_tab?(entry, tab)
    KINDS.fetch(tab).include?(entry.kind) && (tab != "concerts" || ConcertCatalog.category?(entry.category))
  end

  def favorite_concerts
    video_ids = @profile.concert_favorites.where(media_item_id: @items.select(:id)).pluck(:media_item_id).to_set
    return [] if video_ids.empty?

    ConcertCatalog.new(items: @items).concerts.select do |concert|
      concert.video_ids.any? { |id| video_ids.include?(id) }
    end
  end
end
