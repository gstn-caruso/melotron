class ImdbMatchDecision < ApplicationRecord
  belongs_to :media_item, optional: true
  belongs_to :media_collection, class_name: "CatalogGroup", optional: true

  validates :imdb_id, format: { with: ImdbItems::ID }
  validates :status, inclusion: { in: %w[confirmed rejected] }
  validates :media_identity, presence: true

  def confirmed?
    status == "confirmed"
  end
end
