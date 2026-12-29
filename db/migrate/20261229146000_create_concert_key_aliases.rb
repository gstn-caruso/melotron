class CreateConcertKeyAliases < ActiveRecord::Migration[8.1]
  def change
    create_table :concert_key_aliases do |t|
      t.string :source_key, null: false
      t.string :legacy_key, null: false
      t.string :canonical_key, null: false
      t.references :media_item, null: false, foreign_key: { on_delete: :cascade }
      t.index [:source_key, :legacy_key], unique: true
      t.index [:source_key, :canonical_key]
      t.check_constraint "legacy_key <> canonical_key", name: "concert_alias_different_keys"
    end
  end
end
