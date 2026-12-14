class AddFavoriteCacheVersions < ActiveRecord::Migration[8.1]
  def change
    add_column :profiles, :favorites_revision, :integer, default: 0, null: false
    add_column :library_indexes, :scan_token, :string
  end
end
