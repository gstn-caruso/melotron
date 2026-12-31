class CreateTelevisionChannels < ActiveRecord::Migration[8.1]
  def up
    create_table :television_channels do |t|
      t.string :country, null: false
      t.string :name, null: false
      t.string :official_url, null: false
      t.string :stream_url
      t.string :youtube_id
      t.string :official_embed
      t.boolean :authorized, default: false, null: false
      t.boolean :enabled, default: true, null: false
      t.string :seed_key
      t.timestamps
      t.index [:country, :official_url], unique: true
      t.index :seed_key, unique: true
    end
    TelevisionChannel.install_defaults!
  end

  # A deployed channel registry contains durable operator-created data. A code
  # rollback can ignore this additive table; dropping it is not a safe rollback.
  def down
    raise ActiveRecord::IrreversibleMigration, "Television channels contain durable administrator configuration"
  end
end
