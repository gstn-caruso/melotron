# Read only the fields needed to classify shelves, preserving the cheap scan
# projection for unenhanced entries. Materialize other entries in bounded
# batches to reuse the catalogue's effective metadata and identity policy.
class HomeEditorialEntries
  Entry = Data.define(:id, :category, :year, :parent_id, :genres, :countries, :manual_genres, :manual_countries) do
    def argentine?
      if manual_countries || countries.any?
        countries.any? { |country| MediaText.normalize(country) == "argentina" }
      else
        MediaText.normalize(category) == "cine argentino"
      end
    end

    def genre_keys(episode_genres = [])
      GenreVocabulary.editorial_keys(manual_genres ? genres : genres + episode_genres)
    end
  end

  def self.for(scope)
    model = scope.model
    collection = model == MediaCollection
    columns = [:id, :category, model.display_year_expression,
      collection ? Arel.sql("NULL") : :media_collection_id,
      collection ? Arel.sql("NULL") : :genres, model.catalog_classification_metadata_expression]
    rows = scope.pluck(*columns)
    enriched_ids = rows.filter_map { |id, _, _, _, _, metadata| id if metadata.to_i == 1 }
    effective = {}
    scope.where(id: enriched_ids).reorder(nil).with_catalog_metadata_identities.find_each(batch_size: 100) do |entry|
      effective[entry.id] = [entry.catalog_genres, entry.catalog_countries, entry.manual_genres?, entry.manual_countries?]
    end if enriched_ids.any?

    rows.map do |id, category, year, parent_id, genres, _|
      classification = effective.fetch(id) { [Array(genres), [], false, false] }
      Entry.new(id, category, year, parent_id, *classification)
    end
  end
end
