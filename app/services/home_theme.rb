require "digest"

# One primary classification, stored independently of genre, artwork and
# profile activity. Unknown, invalid and stale classifications abstain.
class HomeTheme
  KEYS = %w[power identity inequality bonds survival truth justice memory meaning
    knowledge art other].freeze
  SOURCES = %w[editorial_review].freeze
  EXCLUSIONS = %w[talk interview bonus test_fixture].freeze

  def self.enabled?
    ENV["MELOTRON_HOME_THEMES_ENABLED"] == "1"
  end

  def self.key(identity, data)
    return "other" unless data.is_a?(Hash) && KEYS.include?(data["key"]) &&
      SOURCES.include?(data["source"]) && data["identity"] == signature(identity)

    data.fetch("key")
  end

  def self.record(entry, key:, source:)
    raise ArgumentError, "Invalid theme" unless KEYS.include?(key) && SOURCES.include?(source)

    entry.update!(home_theme: { "key" => key, "source" => source, "identity" => signature(entry.catalog_identity) })
  end

  def self.excluded?(identity, data)
    data.is_a?(Hash) && EXCLUSIONS.include?(data["exclude"]) && SOURCES.include?(data["source"]) &&
      data["identity"] == signature(identity)
  end

  def self.exclude(entry, reason:, source:)
    raise ArgumentError, "Invalid Home exclusion" unless EXCLUSIONS.include?(reason) && SOURCES.include?(source)

    entry.update!(home_theme: { "exclude" => reason, "source" => source, "identity" => signature(entry.catalog_identity) })
  end

  def self.signature(identity)
    Digest::SHA256.hexdigest(identity.to_json)
  end
end
