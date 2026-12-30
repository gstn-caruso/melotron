class Album < CatalogGroup
  def self.sti_name = "album"

  def tracks
    available_items.where(kind: "track")
  end
end
