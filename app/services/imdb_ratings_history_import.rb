class ImdbRatingsHistoryImport
  def initialize(source = MediaSource.new, dataset: ImdbRatingsDataset.new)
    @source = source
    @dataset = dataset
  end

  def refresh(directory: nil)
    return 0 unless @source.configured?

    ids = linked_ids
    today = Time.current.utc.to_date
    observed = ImdbRatingObservation.where(imdb_id: ids, observed_on: today).pluck(:imdb_id)
    pending = ids - observed
    return 0 if pending.empty?

    ratings = @dataset.ratings_for(pending, directory: directory)
    now = Time.current.utc
    # Once the complete file was read successfully, publish a real observation.
    # A missing row is not evidence against observations from earlier dates.
    rows = ratings.filter_map do |id, (rating, votes)|
      { imdb_id: id, observed_on: now.to_date, observed_at: now, rating: rating, votes: votes } if pending.include?(id)
    end
    return 0 if rows.empty?

    ImdbRatingObservation.insert_all(rows, unique_by: [:imdb_id, :observed_on], returning: [:id]).rows.size
  end

  private

  def linked_ids
    scopes = [MediaItem.in_source(@source).where(kind: "movie"), MediaCollection.in_source(@source).where(kind: "series")]
    scopes.flat_map do |scope|
      scope.includes(:imdb_title_match).find_each.filter_map(&:imdb_history_id)
    end.uniq
  end
end
