class CreateImdbRatingObservations < ActiveRecord::Migration[8.1]
  def change
    create_table :imdb_rating_observations do |t|
      t.string :imdb_id, null: false
      t.date :observed_on, null: false
      t.datetime :observed_at, null: false
      t.decimal :rating, precision: 3, scale: 1, null: false
      t.integer :votes, null: false
      t.index [:imdb_id, :observed_on], unique: true
      t.check_constraint "rating >= 1 AND rating <= 10", name: "imdb_rating_observations_valid_rating"
      t.check_constraint "votes > 0", name: "imdb_rating_observations_positive_votes"
    end
  end
end
