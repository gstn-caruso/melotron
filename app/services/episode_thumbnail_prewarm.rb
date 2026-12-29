# Explicit, bounded local cache warm-up. Never invoked by a view or HTTP request.
class EpisodeThumbnailPrewarm
  DEFAULT_LIMIT = 12
  MAX_LIMIT = 20
  Result = Data.define(:cached, :generated, :failed, :remaining)

  def initialize(source: MediaSource.new, files: ->(entry, source) { MediaFiles.new(entry, source) })
    @source = source
    @files = files
  end

  def call(series_id:, season:, limit: DEFAULT_LIMIT)
    raise ArgumentError, "Límite entre 1 y #{MAX_LIMIT}." unless limit.is_a?(Integer) && (1..MAX_LIMIT).cover?(limit)

    series = MediaCollection.in_source(@source).where(kind: "series").find(series_id)
    entries = series.available_items.includes(:imdb_title_match, :imdb_match_decisions, media_collection: :imdb_match_decisions).load
    list = SeriesEpisodes.new(series, entries: entries, progress: {}, ratings: ImdbEpisodeRatings.new(series, entries), requested: season)
    raise ArgumentError, "Temporada inválida." unless list.selected == season && list.seasons.key?(season)

    cached = generated = failed = remaining = 0
    list.rows.each do |card|
      files = @files.call(card.entry, @source)
      if files.cached_thumbnail
        cached += 1
      elsif generated + failed >= limit
        remaining += 1
      else
        begin
          files.prewarm_thumbnail
          files.cached_thumbnail ? generated += 1 : failed += 1
        rescue MediaSource::Unavailable, MediaFiles::ConversionError, SystemCallError
          failed += 1
        end
      end
    end
    Result.new(cached, generated, failed, remaining)
  end
end
