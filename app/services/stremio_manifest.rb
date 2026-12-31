class StremioManifest
  TYPES = %w[movie series].freeze
  SEGMENT = /\A[a-zA-Z0-9_-]{1,80}\z/
  IMDB = /\Att\d{7,12}\z/
  EPISODE = /\Att\d{7,12}:\d{1,4}:\d{1,4}\z/

  def initialize(data)
    @data = data
    raise StremioTransport::Unavailable unless text(data["id"]).present? && text(data["name"]).present?
  end

  def catalogs
    hashes(@data["catalogs"]).filter_map do |catalog|
      next unless TYPES.include?(catalog["type"]) && catalog["id"].is_a?(String) && SEGMENT.match?(catalog["id"])
      next unless supports?("catalog", catalog["type"])

      extra = hashes(catalog["extra"])
      required = extra.select { it["isRequired"] == true }.map { it["name"] }
      next unless (required - ["search"]).empty?

      { type: catalog["type"], id: catalog["id"], name: text(catalog["name"]).presence || catalog["id"],
        search: extra.any? { it["name"] == "search" }, required_search: required.include?("search") }
    end
  end

  def supports?(resource, type, id = nil)
    return false unless TYPES.include?(type)

    list(@data["resources"]).any? do |entry|
      details = entry.is_a?(String) ? { "name" => entry } : entry
      next false unless details.is_a?(Hash) && details["name"] == resource && list(details.fetch("types", @data["types"])).include?(type)
      prefixes = list(details.fetch("idPrefixes", @data["idPrefixes"])).grep(String)
      id.nil? || prefixes.empty? || prefixes.any? { id.start_with?(it) }
    end
  end

  def self.hashes(value, limit: 100)
    value.is_a?(Array) ? value.first(limit).grep(Hash) : []
  end

  def self.text(value)
    value.is_a?(String) ? value.first(500) : ""
  end

  private

  def hashes(value) = self.class.hashes(value)
  def text(value) = self.class.text(value)
  def list(value) = value.is_a?(Array) ? value.first(100) : []
end
