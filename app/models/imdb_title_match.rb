class ImdbTitleMatch < ApplicationRecord
  belongs_to :media_item, optional: true
  belongs_to :media_collection, optional: true
end
