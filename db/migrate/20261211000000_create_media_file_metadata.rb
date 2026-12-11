class CreateMediaFileMetadata < ActiveRecord::Migration[8.1]
  def change
    create_table :media_file_metadata do |t|
      t.references :media_item, null: false, foreign_key: true, index: { unique: true }
      t.bigint :byte_size, null: false
      t.datetime :file_modified_at, null: false
      t.json :data, null: false
      t.timestamps
    end
  end
end
