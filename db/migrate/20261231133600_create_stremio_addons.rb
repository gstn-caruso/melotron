class CreateStremioAddons < ActiveRecord::Migration[8.1]
  def change
    create_table :stremio_addons do |t|
      t.string :name, null: false
      t.string :manifest_url, null: false
      t.string :video_origin
      t.boolean :enabled, null: false, default: false
      t.boolean :authorized, null: false, default: false
      t.timestamps
    end
    add_index :stremio_addons, :manifest_url, unique: true
  end
end
