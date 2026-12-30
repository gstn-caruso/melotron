class CollectionFavorite < ApplicationRecord
  belongs_to :profile
  belongs_to :media_collection, class_name: "CatalogGroup"
end
