class AddAccentColorToProfiles < ActiveRecord::Migration[8.1]
  def change
    add_column :profiles, :accent_color, :string
  end
end
