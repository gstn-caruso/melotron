class MediaItem < ApplicationRecord
  belongs_to :media_collection, optional: true
  has_many :media_activities, dependent: :destroy
  has_one :imdb_title_match, dependent: :delete

  scope :in_source, ->(source) { where(source_key: source.key, available: true) }
  scope :matching, ->(query) { where("search_text LIKE ?", "%#{sanitize_sql_like(MediaText.normalize(query))}%") }
  scope :in_playback_order, -> {
    order(:season, :episode).order(Arel.sql("COALESCE(disc, 1)"), :track, :relative_path)
  }

  def audio?
    kind == "track"
  end

  def imdb_identity
    [title, original_title, year, imdb_id].to_json
  end

  def official_imdb_match
    imdb_title_match if imdb_title_match&.media_identity == imdb_identity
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
