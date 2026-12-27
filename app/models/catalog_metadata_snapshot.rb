class CatalogMetadataSnapshot
  attr_reader :sources

  def initialize(identity, persisted)
    @identity = identity
    @document = persisted["identity"] == identity ? persisted : {}
    @sources = @document.fetch("sources", {})
  end

  def source(provider)
    sources.fetch(provider, {})
  end

  def content(provider)
    source(provider).except("checked_at")
  end

  def input_id(provider)
    source(provider)["input_id"]
  end

  def fresh?(provider, at:)
    data = source(provider)
    checked_at = data["checked_at"]
    return false unless checked_at

    valid_for = data["url"].present? ? 90.days : 7.days
    checked_at > (at - valid_for).to_i
  end

  def recording(provider, data, input_id: nil, at:)
    result = data.merge("checked_at" => at.to_i)
    result["input_id"] = input_id unless input_id.nil?
    @document.merge("identity" => @identity, "sources" => sources.merge(provider => result))
  end
end
