class CreateTelevisionChannels < ActiveRecord::Migration[8.1]
  class Channel < ActiveRecord::Base
    self.table_name = "television_channels"
  end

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
    Channel.reset_column_information
    rows = JSON.parse(File.read(File.join(__dir__, "data", "20261229161200_television_channels.json")))
    now = Time.current
    Channel.insert_all!(rows.map do |row|
      # Historical seed membership and identity are independent of future runtime
      # models, catalog geometry and mutable current seed lists.
      key = Digest::SHA256.hexdigest("#{row.fetch('country')}\0#{row.fetch('official_url')}")
      { "authorized" => false, "youtube_id" => nil, "official_embed" => nil, "stream_url" => nil }.merge(row).merge(
        "seed_key" => key, "enabled" => true, "created_at" => now, "updated_at" => now)
    end)
  end

  # A deployed channel registry contains durable operator-created data. A code
  # rollback can ignore this additive table; dropping it is not a safe rollback.
  def down
    raise ActiveRecord::IrreversibleMigration, "Television channels contain durable administrator configuration"
  end
end
