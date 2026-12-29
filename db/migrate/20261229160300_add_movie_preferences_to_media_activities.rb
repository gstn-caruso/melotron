class AddMoviePreferencesToMediaActivities < ActiveRecord::Migration[8.1]
  def change
    add_column :media_activities, :movie_reaction, :string
    add_column :media_activities, :movie_hidden, :boolean, default: false, null: false
  end
end
