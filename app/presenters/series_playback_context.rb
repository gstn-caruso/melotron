# A direct play from a series list returns to the actual section and row,
# not to a caller-supplied URL. An episode-detail play retains its section.
class SeriesPlaybackContext
  def self.for(item, params)
    from_list = params[:desde_serie] == "1"
    return unless from_list || SeriesEpisodes.valid_section_key?(params[:temporada])

    collection = item.media_collection
    return unless collection&.kind == "series" && collection.available? && collection.source_key == item.source_key

    ratings = ImdbEpisodeRatings.new(collection, [item])
    episodes = SeriesEpisodes.new(collection, entries: [item], progress: {}, ratings: ratings, requested: params[:temporada])
    return unless episodes.rows.any?

    new(item, collection, episodes.selected, from_list: from_list)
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
