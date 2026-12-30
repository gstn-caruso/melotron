# A short public Wikipedia extract, only from the sitelink of an exact person
# QID and a returned page whose wikibase_item is that same QID. No title search.
class CatalogPersonBiographyImport
  WIKIDATA = "https://www.wikidata.org/w/api.php".freeze
  MAX_TEXT = 400
  MAX_CARD = 200
  Result = Data.define(:extracts, :complete)

  def initialize(client)
    @client = client
  end

  def for(identity)
    extracts = {}
    return Result.new(extracts, false) unless identity&.provider == "wikidata" && ScreenPersonIdentity.parse(identity.attributes) == identity
    response = @client.get(WIKIDATA, action: "wbgetentities", ids: identity.id, props: "sitelinks", sitefilter: "eswiki|enwiki", format: "json")
    raise CatalogMetadataClient::Unavailable, "Invalid public biography identity" unless response.is_a?(Hash) && !response.key?("error")
    entity = response.dig("entities", identity.id)
    raise CatalogMetadataClient::Unavailable, "Invalid public biography identity" unless entity.is_a?(Hash) && entity["id"] == identity.id && !entity.key?("missing")
    %w[es en].each do |language|
      site = "#{language}wiki"
      link = entity.dig("sitelinks", site)
      next unless link.is_a?(Hash) && link["site"] == site && text?(link["title"], 250)
      # A provider we did not query is not a negative result. Preserve
      # any already verified locale and leave the shared expiry due.
      return Result.new(extracts, false) unless @client.available?("wikipedia")
      extract = article(identity, language, link["title"])
      extracts[language] = extract if extract
    end
    Result.new(extracts, true)
  rescue CatalogMetadataClient::Unavailable
    Result.new(extracts, false)
  end

  private

  def article(identity, language, title)
    data = @client.get("https://#{language}.wikipedia.org/w/api.php", action: "query", titles: title,
      prop: "extracts|pageprops|info", exintro: 1, explaintext: 1, exsentences: 4,
      ppprop: "wikibase_item", redirects: 1, format: "json", formatversion: 2, maxlag: 5)
    raise CatalogMetadataClient::Unavailable, "Invalid public biography response" unless data.is_a?(Hash) && !data.key?("error")
    pages = data.dig("query", "pages")
    return unless pages.is_a?(Array) && pages.one?
    page = pages.first
    return unless page.is_a?(Hash) && page["ns"] == 0 && page.dig("pageprops", "wikibase_item") == identity.id &&
      text?(page["title"], 250) && page["lastrevid"].is_a?(Integer) && page["lastrevid"].positive?
    excerpt = page["extract"]
    return unless excerpt.is_a?(String) && excerpt.length <= 4000
    # Avoid cutting initials, common honorifics and abbreviations such as
    # EE. UU. Ambiguous boundaries remain joined, never invented fragments.
    sentences = excerpt.squish.split(/(?<=[.!?])(?<!\b[[:upper:]]\.)(?<!\b[[:upper:]]{2}\.)(?<!\bSr\.)(?<!\bSra\.)(?<!\bDr\.)(?<!\bDra\.)(?<!\bMr\.)(?<!\bMrs\.)\s+(?=[[:upper:]])/)
    complete = ->(sentence) { text?(sentence, MAX_TEXT) && sentence.match?(/[.!?]\z/) && sentence.length >= 45 }
    # Prefer a complete contiguous pair. Do not join separated fragments or
    # cut a sentence in half to reach a character budget.
    chosen = sentences.each_cons(2).find { |pair| pair.all?(&complete) && pair.join(" ").length <= MAX_TEXT } || sentences.select(&complete).first(1)
    return if chosen.empty?
    card = chosen.find { |sentence| sentence.length <= MAX_CARD }
    { "text" => chosen.join(" "), "card" => card, "title" => page.fetch("title"), "revision" => page.fetch("lastrevid") }.compact
  end

  def text?(value, max)
    value.is_a?(String) && value.present? && value.length <= max && !value.match?(/[<>\p{Cc}]/)
  end
end
