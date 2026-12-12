module ScreenTitle
  extend ActiveSupport::Concern

  included do
    has_many :media_comments, dependent: :delete_all
    has_many :media_ratings, dependent: :delete_all
    has_many :film_sources, dependent: :delete_all
    has_one :imdb_title_match, dependent: :delete
  end

  def imdb_identity
    [title, original_title, year, imdb_id].to_json
  end

  def local_imdb_id
    imdb_id || ImdbItems.id_from(relative_path)
  end

  def official_imdb_match
    imdb_title_match if imdb_title_match&.media_identity == imdb_identity
  end

  def imdb_score
    ImdbItems.community_rating(official_imdb_match&.rating) || ImdbItems.community_rating(imdb_rating)
  end

  def external_film_sources
    identity = imdb_identity
    film_sources.select { |source| source.media_identity == identity }.sort_by(&:origin)
      .group_by(&:provider).transform_values do |sources|
        sources.find { |source| source.rating.present? } || sources.first
      end
  end
end
