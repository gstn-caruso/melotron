# Update only the current rating and vote count for a verified, still
# available title. The complete official dataset is read before any write.
class ImdbCurrentRatingsImport
  def initialize(source = MediaSource.new, dataset: ImdbRatingsDataset.new)
    @source = source
    @dataset = dataset
  end

  def refresh(directory: nil)
    return 0 unless @source.configured?

    entries = linked_entries
    return 0 if entries.empty?

    ratings = @dataset.ratings_for(entries.map(&:last).uniq, directory: directory)
    ApplicationRecord.transaction do
      entries.count do |entry, expected_id|
        rating, votes = ratings[expected_id]
        next false unless rating && votes

        entry.with_lock do
          next false unless entry.available? && entry.source_key == @source.key &&
            entry.imdb_history_id == expected_id

          refresh_rating(entry, expected_id, rating, votes)
        end
      end
    end
  end

  private

  def linked_entries
    scopes = [MediaItem.in_source(@source).where(kind: "movie"), MediaCollection.in_source(@source).where(kind: "series")]
    scopes.flat_map do |scope|
      scope.with_catalog_metadata_identities.find_each.filter_map do |entry|
        id = entry.imdb_history_id
        [entry, id] if id
      end
    end
  end

  def refresh_rating(entry, id, rating, votes)
    # The ratings dataset confirms a score, not the candidate's title or
    # type. Never create or rebind an official match based only on its row.
    match = entry.official_imdb_match
    confirmed = match&.imdb_id == id
    rating_changed = confirmed && match.rating != rating
    match.update!(rating: rating) if rating_changed

    snapshot = entry.catalog_metadata_snapshot
    previous = entry.imported_metadata.fetch("imdb", {})
    previous = {} unless previous["input_id"] == id
    data = previous.merge("input_id" => id, "match_identity" => entry.imdb_match_identity,
      "url" => "https://www.imdb.com/title/#{id}/", "num_votes" => votes)
    if confirmed
      data.delete("current_rating")
    else
      data["current_rating"] = rating
    end
    metadata_changed = snapshot.source("imdb") != data
    entry.update_columns(catalog_metadata: snapshot.amending("imdb", data)) if metadata_changed
    rating_changed || metadata_changed
  end
end
