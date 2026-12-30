# A direct play from a series list returns to the actual section and row,
# not to a caller-supplied URL. An episode-detail play retains its section.
class SeriesPlaybackContext
  attr_reader :section
  def self.for(item, params, hidden_ids: Set.new)
    from_list = params[:desde_serie] == "1"
    return unless from_list || SeriesEpisodes.valid_section_key?(params[:temporada])

    collection = item.media_collection
    return unless collection&.kind == "series" && collection.available? && collection.source_key == item.source_key

    entries = collection.available_items.where.not(id: hidden_ids.to_a).includes(:file_metadata, :imdb_title_match, :imdb_match_decisions, media_collection: :imdb_match_decisions).load
    ratings = ImdbEpisodeRatings.new(collection, entries)
    episodes = SeriesEpisodes.new(collection, entries: entries, progress: {}, ratings: ratings, requested: nil)
    section = episodes.sections.find { |_, cards| cards.any? { |card| card.entry.id == item.id } }&.first
    return unless section

    new(item, collection, section, from_list: from_list)
  end

  def initialize(item, collection, section, from_list:)
    @item, @collection, @section, @from_list = item, collection, section, from_list
  end

  def return_path(routes)
    if @from_list
      routes.media_collection_path(@collection, temporada: @section, anchor: "episode-#{@item.id}")
    else
      routes.media_item_path(@item, temporada: @section)
    end
  end

  def playback_params
    @from_list ? { desde_serie: 1, temporada: @section } : { temporada: @section }
  end

  def next_playback_params
    @from_list ? { desde_serie: 1 } : {}
  end
end
