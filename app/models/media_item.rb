class MediaItem < ApplicationRecord
  self.inheritance_column = :kind

  include Reproducible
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

  validates :kind, inclusion: { in: %w[movie episode track video] }
  # Reclassification keeps the original ID. Existing callers can update the
  # indexed kind; a fresh base-table read resolves its concrete type.
  before_save :allocate_reclassified_movie_slug, if: -> { persisted? && will_save_change_to_kind? && kind == "movie" && movie_slug.nil? }

  def self.sti_class_for(name)
    case name
    when "movie" then Movie
    when "episode" then Episode
    when "track" then Track
    when "video" then Video
    else raise ActiveRecord::SubclassNotFound, "Unknown media item kind"
    end
  end

  # Keep the existing DOM/form key for persisted catalogue references.
  def self.model_name
    @model_name ||= ActiveModel::Name.new(self, nil, "MediaItem")
  end

  scope :in_playback_order, -> {
    order(:season, :episode).order(Arel.sql("COALESCE(disc, 1)"), :track, :relative_path)
  }

  def collection_members
    return MediaItem.none unless media_collection_id

    MediaItem.in_source_key(source_key).where(media_collection_id: media_collection_id).in_playback_order
  end

  def album
    media_collection if media_collection.is_a?(Album)
  end

  def series
    media_collection if media_collection.is_a?(Series)
  end

  def audio? = false
  def video_preferences_supported? = false
  def screen_feedback_supported? = false
  def series_or_self = self

  # Only Movie owns the external movie synopsis. The generic coverage
  # projection can ask any media item whether such evidence is current.
  def wikipedia_synopsis_current? = false

  def subtitle_label(index)
    language = subtitles.fetch(index).split(".")[-2]
    self.class.subtitle_language(language, index)
  end

  private def allocate_reclassified_movie_slug
    self.movie_slug = MovieSlug.allocate(self)
  end

  def self.subtitle_language(language, index)
    locale = { "es" => "es", "spa" => "es", "en" => "en", "eng" => "en",
      "pt" => "pt", "por" => "pt", "fr" => "fr", "fra" => "fr" }[language]
    locale ? I18n.t("subtitles.#{locale}") : I18n.t("subtitles.track", index: index + 1)
  end
end
