class MediaItem < ApplicationRecord
  include ScreenTitle
  include CatalogMetadata
  include CatalogEntry
  include ManualCatalogMetadata
  include ArtistCredited

  SCREEN_KINDS = %w[movie episode].freeze
  VIDEO_KINDS = %w[movie episode video].freeze

  belongs_to :media_collection, class_name: "CatalogGroup", optional: true
  has_many :media_activities, dependent: :destroy
  has_many :concert_favorites, dependent: :delete_all
  has_one :file_metadata, class_name: "MediaFileMetadata", dependent: :delete
  has_one :library_audit_observation, dependent: :delete

  before_save :allocate_movie_slug, if: -> { kind == "movie" && (new_record? || movie_slug.nil?) }

  private def allocate_movie_slug
    self.movie_slug = MovieSlug.allocate(self)
  end

  scope :in_playback_order, -> {
    order(:season, :episode).order(Arel.sql("COALESCE(disc, 1)"), :track, :relative_path)
  }

  def collection_members
    return self.class.none unless media_collection_id

    self.class.in_source_key(source_key).where(media_collection_id: media_collection_id).in_playback_order
  end

  def album
    media_collection if media_collection.is_a?(Album)
  end

  def series
    media_collection if media_collection.is_a?(Series)
  end

  def audio?
    kind == "track"
  end

  def video_preferences_supported? = VIDEO_KINDS.include?(kind)

  def screen_feedback_supported?
    SCREEN_KINDS.include?(kind) || (kind == "video" && ExtraVideo.new(self).extra?)
  end

  def series_or_self
    return self unless kind == "episode"

    return self unless series&.available? && series.source_key == source_key

    series
  end

  def local_imdb_id
    return super unless kind == "episode"
    return imdb_id if imdb_id && imdb_id != media_collection&.local_imdb_id

    ImdbItems.id_from(File.basename(relative_path))
  end

  def film_synopsis
    wikipedia = wikipedia_synopsis_current? ? wikipedia_synopses.fetch("translations") : {}

    [I18n.locale.to_s, "en"].uniq.each do |language|
      local_text = localized_descriptions[language].presence
      return { "text" => local_text, "language" => language } if local_text
      return wikipedia[language] if wikipedia[language].present?
    end

    return { "text" => description } if description.present?

    catalog_wikipedia_synopsis
  end

  def wikipedia_synopsis_current?
    return false unless wikipedia_synopses["identity"] == imdb_identity

    manual_id = manually_confirmed_imdb_id
    stored_id = wikipedia_synopses["imdb_id"]
    !imdb_candidate_rejected?(stored_id) && (manual_id.nil? || stored_id == manual_id)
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
