module ArtistCredited
  extend ActiveSupport::Concern

  included do
    scope :credited_to, ->(credit) { credit.key ? where(artist_key: credit.key) : none }
    before_save :refresh_artist_key
  end

  def artist_credit
    ArtistCredit.new(artist)
  end

  private

  def refresh_artist_key
    self.artist_key = artist_credit.key
  end
end
