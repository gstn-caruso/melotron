# Deliberately disabled until a dedicated, reviewed Sol bridge contract and
# quota gate exist. Never fall back to a different model or external service.
class CatalogWorkDesignModel
  MODEL = "gpt-6.2-sol".freeze
  class Unavailable < StandardError; end

  def enabled? = false
  def generate(**) = raise(Unavailable)
end
