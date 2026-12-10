class AddFilmSynopsesToMediaItems < ActiveRecord::Migration[8.1]
  def change
    add_column :media_items, :localized_descriptions, :json, default: {}, null: false
    add_column :media_items, :wikipedia_synopses, :json, default: {}, null: false
  end
end
