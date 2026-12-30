class Profile < ApplicationRecord
  AVATARS = {
    "astronaut" => ["👨‍🚀", "#977bbf"],
    "fox" => ["🦊", "#c7744e"],
    "jellyfish" => ["🪼", "#52a6a1"],
    "robot" => ["🤖", "#6b92c8"],
    "cat" => ["🐱", "#c97d9d"],
    "planet" => ["🪐", "#cc9c57"],
    "ghost" => ["👻", "#858898"],
    "frog" => ["🐸", "#7c9f65"]
  }.freeze

  has_secure_password validations: false
  has_many :media_activities, dependent: :destroy
  has_many :playlists, dependent: :destroy
  has_many :collection_favorites, dependent: :delete_all
  has_many :concert_favorites, dependent: :delete_all
  has_many :catalog_recommendations, dependent: :delete_all
  has_many :media_comments, dependent: :delete_all
  has_many :media_ratings, dependent: :delete_all
  has_many :integration_items, dependent: :delete_all
  has_many :weekly_editions, dependent: :delete_all

  # Legacy public audio association.
  def music_playlists = playlists

  encrypts :lastfm_api_key, :lastfm_api_secret
  serialize :letterboxd_oauth, coder: JSON, type: Hash
  encrypts :letterboxd_oauth

  normalizes :name, with: ->(name) { name.strip }
  normalizes :accent_color, with: ->(color) { color.downcase }
  validates :name, presence: true, length: { maximum: 30 }, uniqueness: { case_sensitive: false }
  validates :avatar, inclusion: { in: AVATARS.keys }
  validates :accent_color, format: { with: /\A#[0-9a-f]{6}\z/ }, allow_nil: true
  validates :password, length: { minimum: 8 }, allow_nil: true
  validate do
    errors.add(:password, :password_too_long) if password && password.bytesize > 72
  end
  validates :lastfm_api_key, :lastfm_api_secret, length: { maximum: 255 }, allow_nil: true

  def avatar_key
    AVATARS.key?(avatar) ? avatar : "astronaut"
  end

  def effective_accent_color
    accent_color || AVATARS.fetch(avatar_key).last
  end

  def lastfm_auth?
    lastfm_api_key.present? && lastfm_api_secret.present?
  end

  def update_lastfm_credentials(api_key:, api_secret:)
    with_lock do
      previous_key = lastfm_api_key
      key = api_key.presence || previous_key
      return false if key.blank?

      secret = api_secret.presence || (lastfm_api_secret if key == previous_key)
      update(lastfm_api_key: key, lastfm_api_secret: secret)
    end
  end
end
