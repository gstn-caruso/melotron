module ScreenTitle
  extend ActiveSupport::Concern

  included do
    has_many :media_comments, dependent: :delete_all
    has_many :media_ratings, dependent: :delete_all
    has_many :film_sources, dependent: :delete_all
    has_one :imdb_title_match, dependent: :delete
  end

  def rate_by(profile, value)
    rating = MediaRating.parse(value)
    return false unless rating

    title_key = self.class.reflect_on_association(:media_ratings).foreign_key
    media_ratings.upsert({ profile_id: profile.id, rating: rating }, unique_by: [title_key, :profile_id])
    true
  end

  def remove_rating_by(profile)
    media_ratings.where(profile: profile).delete_all
  end

  def imdb_identity
    fields = [title, original_title, year, imdb_id]
    fields.concat(episode_position_identity) if kind == "episode"
    fields.to_json
  end

  def episode_position_identity
    [media_collection_id, season, episode, media_collection&.imdb_identity]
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
