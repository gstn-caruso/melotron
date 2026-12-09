class AddProfileCredentials < ActiveRecord::Migration[8.1]
  def change
    add_column :profiles, :password_digest, :string
    add_column :profiles, :avatar, :string, null: false, default: "astronaut"
  end
end
