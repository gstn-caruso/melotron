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

  def enrichment_attempt(provider)
    @document.fetch("enrichment_attempts", {}).fetch(provider, {})
  end

  def recording_enrichment(provider, identity, outcome, at:, reason: nil)
    attempts = @document.fetch("enrichment_attempts", {}).merge(provider => {
      "identity" => identity, "outcome" => outcome, "at" => at.to_i, "reason" => reason
    }.compact)
    @document.merge("identity" => @identity, "sources" => sources, "enrichment_attempts" => attempts)
  end

  def fresh?(provider, at:)
    data = source(provider)
    checked_at = data["checked_at"]
    return false unless checked_at

    valid_for = data["url"].present? ? 90.days : 7.days
    checked_at > (at - valid_for).to_i
  end

  # A partial refresh replaces the source document without changing the
  # timestamp of the full metadata import. The caller owns the field merge.
  def amending(provider, data)
    @document.merge("identity" => @identity, "sources" => sources.merge(provider => data))
  end

  def recording(provider, data, input_id: nil, at:)
    result = data.merge("checked_at" => at.to_i)
    result["input_id"] = input_id unless input_id.nil?
    amending(provider, result)
  end
end
