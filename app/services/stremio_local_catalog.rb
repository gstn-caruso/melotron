class StremioLocalCatalog
  def initialize(movies:, series:)
    @titles = { "movie" => movies, "series" => series }
  end

  def find(type, imdb)
    index(type)[imdb]
  end

  def external_results(results)
    results.reject { find(it.fetch("type"), it.fetch("id")) }
  end

  private

  def index(type)
    @indexes ||= {}
    @indexes[type] ||= @titles.fetch(type).includes(:imdb_title_match, :imdb_match_decisions).order(:id).each_with_object({}) do |title, result|
      id = title.catalog_imdb_id
      result[id] ||= title if id.present?
    end
  end
end
