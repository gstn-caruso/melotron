class ImdbTitleMatch < ApplicationRecord
  belongs_to :media_item, optional: true
  belongs_to :media_collection, class_name: "CatalogGroup", optional: true
end
