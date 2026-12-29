class ScreenPersonIdentity < Data.define(:provider, :id)
  IDENTIFIERS = {
    "wikidata" => /\AQ[1-9]\d*\z/,
    "imdb" => /\Anm\d{7,12}\z/,
    "tmdb" => /\A[1-9]\d*\z/
  }.freeze
  ROLES = %w[director cast].freeze

  def self.parse(value)
    return unless value.is_a?(Hash)

    provider = value["provider"]
    id = value["id"]
    return unless id.is_a?(String) && id.size <= 32 && IDENTIFIERS[provider]&.match?(id)

    new(provider, id)
  end

  def self.from_credit(credit) = parse(credit["person"])

  def attributes = { "provider" => provider, "id" => id }
end
