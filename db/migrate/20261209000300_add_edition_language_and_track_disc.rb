class AddEditionLanguageAndTrackDisc < ActiveRecord::Migration[8.1]
  def change
    add_column :media_items, :disc, :integer
    add_column :weekly_editions, :locale, :string, default: "es", null: false
    remove_index :weekly_editions, [:profile_id, :source_key, :week], unique: true
    add_index :weekly_editions, [:profile_id, :source_key, :week, :locale], unique: true
  end
end
