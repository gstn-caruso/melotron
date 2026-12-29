class RefreshImdbRatingsJob < ApplicationJob
  limits_concurrency key: "imdb-current-ratings", duration: 10.minutes, on_conflict: :discard

  def perform
    ImdbCurrentRatingsImport.new.refresh
  end
end
