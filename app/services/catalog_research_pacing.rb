# Apply the same pause before and after a research opportunity while its
# caller owns the shared provider lock, including when a provider raises.
module CatalogResearchPacing
  INTERVAL = 1.1

  def self.around(sleeper:)
    sleeper.call(INTERVAL)
    yield
  ensure
    sleeper.call(INTERVAL)
  end
end
