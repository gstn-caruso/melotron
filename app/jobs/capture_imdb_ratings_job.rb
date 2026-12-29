class CaptureImdbRatingsJob < ApplicationJob
  limits_concurrency key: "imdb-ratings-history", duration: 10.minutes, on_conflict: :discard

  def perform
    ImdbRatingsHistoryImport.new.refresh
  end
end
