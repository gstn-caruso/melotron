class MediaItem < ApplicationRecord
  belongs_to :media_collection, optional: true
  has_many :media_activities, dependent: :destroy
  has_many :film_sources, dependent: :delete_all
  has_one :imdb_title_match, dependent: :delete
  has_one :file_metadata, class_name: "MediaFileMetadata", dependent: :delete

  scope :in_source, ->(source) { where(source_key: source.key, available: true) }
  scope :matching, ->(query) { where("search_text LIKE ?", "%#{sanitize_sql_like(MediaText.normalize(query))}%") }
  scope :in_playback_order, -> {
    order(:season, :episode).order(Arel.sql("COALESCE(disc, 1)"), :track, :relative_path)
  }

  def audio?
    kind == "track"
  end

  def series_or_self
    return self unless kind == "episode"

    series = media_collection
    return self unless series&.kind == "series" && series.available? && series.source_key == source_key

    series
  end

  def imdb_identity
    [title, original_title, year, imdb_id].to_json
  end

  def official_imdb_match
    imdb_title_match if imdb_title_match&.media_identity == imdb_identity
  end

  def external_film_sources
    film_sources.where(media_identity: imdb_identity).order(:origin).group_by(&:provider).transform_values do |sources|
      sources.find { |source| source.rating.present? } || sources.first
    end
  end

  def film_synopsis
    wikipedia = wikipedia_synopses["identity"] == imdb_identity ? wikipedia_synopses.fetch("translations") : {}

    [I18n.locale.to_s, "en"].uniq.each do |language|
      local_text = localized_descriptions[language].presence
      return { "text" => local_text, "language" => language } if local_text
      return wikipedia[language] if wikipedia[language].present?
    end

    { "text" => description } if description.present?
  end

  def extension
    File.extname(relative_path).downcase
  end

  def subtitle_label(index)
    language = subtitles.fetch(index).split(".")[-2]
    self.class.subtitle_language(language, index)
  end

  def self.subtitle_language(language, index)
    locale = { "es" => "es", "spa" => "es", "en" => "en", "eng" => "en",
      "pt" => "pt", "por" => "pt", "fr" => "fr", "fra" => "fr" }[language]
    locale ? I18n.t("subtitles.#{locale}") : I18n.t("subtitles.track", index: index + 1)
  end
end
