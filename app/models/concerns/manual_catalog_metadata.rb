module ManualCatalogMetadata
  extend ActiveSupport::Concern

  def editable_metadata?
    %w[movie series album].include?(kind)
  end

  def display_title
    manual_metadata.fetch("title", title)
  end

  def display_year
    manual_metadata.fetch("year", year)
  end

  def display_synopsis
    if manual_metadata.key?("synopsis")
      text = manual_metadata.fetch("synopsis")
      return { "text" => text } if text.present?
      return
    end

    original_synopsis
  end

  def original_synopsis
    return film_synopsis if kind == "movie"
    return { "text" => description } if description.present?

    catalog_wikipedia_synopsis
  end

  def display_artist
    artists = manual_metadata.dig("credits", "artist")
    artists ? artists.map { |person| person.fetch("name") }.join(" · ").presence : artist
  end

  def display_artist_key
    manual_metadata.fetch("credits", {}).key?("artist") ? manual_artist_key : artist_key
  end

  def manual_genres?
    manual_metadata.key?("genres")
  end

  def manual_countries?
    manual_metadata.key?("countries")
  end

  def manual_fields
    manual_metadata.except("credits").keys + manual_metadata.fetch("credits", {}).keys
  end

  def store_manual_metadata!(document)
    previous=LocalMusicRelationRequests.fingerprint(self)
    artist_names = document.dig("credits", "artist")
    update!(manual_metadata: document,
      manual_artist_key: artist_names && ArtistCredit.new(artist_names.map { |person| person.fetch("name") }.join(" · ")).key,
      manual_search_text: MediaText.normalize(document.except("artwork", "credits").values.flatten.join(" ") +
        " " + document.fetch("credits", {}).values.flatten.map { |person| person.values.join(" ") }.join(" ")))
    LocalMusicRelationRequests.notify_entry(self,previous:previous)
    true
  end
end
