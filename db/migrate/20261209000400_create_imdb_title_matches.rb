class CreateImdbTitleMatches < ActiveRecord::Migration[8.1]
  def change
    create_table :imdb_title_matches do |table|
      table.references :media_item, null: false, foreign_key: true, index: { unique: true }
      table.string :media_identity, null: false
      table.string :imdb_id, null: false
      table.float :rating
      table.timestamps
    end
  end
end
