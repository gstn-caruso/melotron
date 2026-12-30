class SeriesSynopsisGeneration
  def initialize(series, model: CatalogSagaEditorial.model)
    @series = series
    @model = model
    @synopsis = SeriesSynopsis.new(series)
  end

  def call(token)
    expected = @synopsis.claim(token)
    return false unless expected
    unless @model.enabled? && CatalogDescriptionsPolicy.standalone_allowed?(@series)
      return @synopsis.fail_request(token, "disabled")
    end

    response = @model.generate_context(reference: @synopsis.reference, inventory: @synopsis.inventory)
    unless response.is_a?(Hash) && response.keys == ["summary"] && SeriesSynopsis.normalize(response["summary"])
      return @synopsis.fail_request(token, "invalid_response")
    end

    @synopsis.finish_request(token, response["summary"], expected_signature: expected)
  rescue CodexSagaModel::Unavailable
    @synopsis.fail_request(token, "unavailable")
  end
end
