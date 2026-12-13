class CreateLibraryIndexes < ActiveRecord::Migration[8.1]
  def change
    create_table :library_indexes do |table|
      table.string :source_key, null: false, index: { unique: true }
      table.json :folders, null: false, default: []
    end
  end
end
