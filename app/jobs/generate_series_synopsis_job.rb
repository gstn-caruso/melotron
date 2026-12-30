class GenerateSeriesSynopsisJob < ApplicationJob
  limits_concurrency key: ->(collection_id, _token) { collection_id }, duration: 10.minutes, on_conflict: :block

  def perform(collection_id, token)
    series = MediaCollection.in_source(MediaSource.new).find_by(id: collection_id, kind: "series")
    SeriesSynopsisGeneration.new(series).call(token) if series
  end
end
