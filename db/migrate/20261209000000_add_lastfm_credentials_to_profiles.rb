class AddLastfmCredentialsToProfiles < ActiveRecord::Migration[8.1]
  def change
    add_column :profiles, :lastfm_api_key, :text
    add_column :profiles, :lastfm_api_secret, :text
  end
end
