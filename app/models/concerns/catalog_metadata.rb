module CatalogMetadata
  extend ActiveSupport::Concern

  CREDIT_GROUPS = %w[director cast artist performer conductor composer arranger producer].freeze

  def catalog_identity
    [kind, title, original_title, artist, year, imdb_id]
  end

  def imported_metadata
    return {} unless catalog_metadata["identity"] == catalog_identity

    catalog_metadata.fetch("sources")
  end

  def catalog_genres
    genres_from(metadata_entries(imported_metadata))
  end

  def catalog_topics
    topics_from(metadata_entries(imported_metadata))
  end

  def catalog_details
    sources = imported_metadata
    data = metadata_entries(sources)
    credits = CREDIT_GROUPS.to_h do |group|
      people = data.flat_map { |entry| entry.dig("credits", group) || [] }
      people = people.group_by { |person| MediaText.normalize(person.fetch("name")) }.values.map do |variants|
        roles = variants.filter_map { |person| person["role"].presence }.uniq
        variants.first.merge("role" => roles.join(", ").presence).compact
      end
      [group, people]
    end
    credits["artist"] = [{ "name" => artist }] if credits["artist"].empty? && artist.present?

    {
      **topics_from(data),
      credits: credits,
      sources: sources.filter_map { |provider, entry| [provider, entry["url"]] if entry["url"].present? }.to_h
    }
  end

  private

  def metadata_entries(sources)
    [nfo_metadata, sources["cinemeta"], *sources.except("cinemeta").values].compact
  end

  def topics_from(data)
    {
      tags: data.flat_map { |entry| entry.fetch("tags", []) }.uniq { |name| MediaText.normalize(name) },
      genres: genres_from(data)
    }
  end

  def genres_from(data)
    (Array(try(:genres)) + data.flat_map { |entry| entry.fetch("genres", []) })
      .uniq { |name| MediaText.normalize(name) }
  end
end
