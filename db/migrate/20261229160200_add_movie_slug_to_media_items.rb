class AddMovieSlugToMediaItems < ActiveRecord::Migration[8.1]
  class IndexedItem < ActiveRecord::Base
    self.table_name = "media_items"
  end

  def up
    add_column :media_items, :movie_slug, :string
    add_index :media_items, [:source_key, :movie_slug], unique: true
    IndexedItem.reset_column_information
    MovieSlug.assign_missing!(IndexedItem.all)
  end

  def down
    remove_index :media_items, [:source_key, :movie_slug]
    remove_column :media_items, :movie_slug
  end
end
