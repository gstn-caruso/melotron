class AddCurationAndFilmReviews < ActiveRecord::Migration[8.1]
  def change
    add_column :profiles, :letterboxd_oauth, :text
    add_column :profiles, :imdb_import, :json, default: {}, null: false

    add_column :media_items, :imdb_id, :string
    add_column :media_items, :tmdb_id, :integer
    add_column :media_items, :imdb_rating, :float

    add_column :media_activities, :completed_at, :datetime
    add_column :media_activities, :rating, :float
    add_column :media_activities, :review, :text
    add_column :media_activities, :review_spoilers, :boolean, default: false, null: false
    add_column :media_activities, :letterboxd_publication, :json, default: {}, null: false
    reversible do |direction|
      direction.up do
        execute "UPDATE media_activities SET completed_at = played_at WHERE completed = 1"
      end
    end

    create_table :weekly_editions do |table|
      table.references :profile, null: false, foreign_key: true
      table.string :source_key, null: false
      table.date :week, null: false
      table.json :shelves, default: [], null: false
      table.datetime :requested_at
      table.timestamps
      table.index [:profile_id, :source_key, :week], unique: true
    end
  end
end
