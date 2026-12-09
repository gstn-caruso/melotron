class Profile < ApplicationRecord
  AVATARS = {
    "astronaut" => ["👨‍🚀", "violet"],
    "fox" => ["🦊", "orange"],
    "jellyfish" => ["🪼", "teal"],
    "robot" => ["🤖", "blue"],
    "cat" => ["🐱", "pink"],
    "planet" => ["🪐", "gold"],
    "ghost" => ["👻", "slate"],
    "frog" => ["🐸", "green"]
  }.freeze

  has_secure_password validations: false
  has_many :media_activities, dependent: :destroy
  has_many :integration_items, dependent: :delete_all
  has_many :weekly_editions, dependent: :delete_all

  encrypts :lastfm_api_key, :lastfm_api_secret
  serialize :letterboxd_oauth, coder: JSON, type: Hash
  encrypts :letterboxd_oauth

  normalizes :name, with: ->(name) { name.strip }
  validates :name, presence: true, length: { maximum: 30 }, uniqueness: { case_sensitive: false }
  validates :avatar, inclusion: { in: AVATARS.keys }
  validates :password, length: { minimum: 8 }, allow_nil: true
  validate do
    errors.add(:password, :password_too_long) if password && password.bytesize > 72
  end
  validates :lastfm_api_key, :lastfm_api_secret, length: { maximum: 255 }, allow_nil: true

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
