class CreateIntegrationItems < ActiveRecord::Migration[8.1]
  def change
    create_table :integration_items do |t|
      t.references :profile, null: false, foreign_key: true, index: false
      t.string :provider, null: false
      t.string :origin, null: false
      t.string :kind, null: false
      t.string :title, null: false
      t.text :body, null: false
      t.string :url
      t.datetime :occurred_at
      t.timestamps

      t.index [:profile_id, :provider, :origin]
      t.index [:profile_id, :provider, :occurred_at]
    end
  end
end
