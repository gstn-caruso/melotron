class ConcertFavorite < ApplicationRecord
  belongs_to :profile
  belongs_to :media_item
end
