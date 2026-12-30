require "uri"

# Public evidence only: exact QID from existing director credit, P27/P18
# from Wikidata and an explicitly reusable Commons image. No title searches.
class CatalogPersonProfilesImport
  WIKIDATA = "https://www.wikidata.org/w/api.php".freeze
  COMMONS = "https://commons.wikimedia.org/w/api.php".freeze
  MAX_PEOPLE = 2
  MAX_RETRY_PEOPLE = 6
  # The Commons API appends these three exact tracking parameters to some
  # thumbnails. Strip them only at this trusted-response boundary, never
  # loosen the generic URL validator or forward them to a media host.
  THUMBNAIL_TRACKERS = %w[utm_source=commons.wikimedia.org utm_campaign=imageinfo utm_content=thumbnail].sort.freeze

  def initialize(source, client:, portrait: CatalogPersonPortrait.new, cache_factory: ->(identity) { CatalogPersonProfile.new(identity) })
    @source, @client, @portrait, @cache_factory = source, client, portrait, cache_factory
  end

  def call
    directors = CatalogPeople.new(items: MediaItem.in_source(@source), collections: CatalogGroup.in_source(@source)).featured_directors
    imported = 0
    pending = directors.filter_map.with_index do |director, rank|
      profile = @cache_factory.call(director.identity)
      [director.identity, profile.biography_fresh? ? 1 : 0, rank] unless profile.fresh? && !profile.biography_due? && !profile.identity_facts_due? && !profile.citizenship_flag_due?
    end
    # New biographies cannot be starved by recurring portrait-only failures.
    pending.sort_by { |_, priority, rank| [priority, rank] }.first(MAX_PEOPLE).each do |identity, _, _|
      break unless @client.available?("wikidata")
      profile = @cache_factory.call(identity)
      needs_full_profile = !profile.fresh?
      changed = needs_full_profile && import(identity)
      if @client.available?("wikidata") && profile.biography_fresh? && profile.identity_facts_due?
        changed = enrich_identity_facts(identity, profile) || changed
      end
      if !needs_full_profile && @client.available?("wikidata") && profile.biography_fresh? && !profile.identity_facts_due? && profile.citizenship_flag_due?
        changed = enrich_citizenship_flags(profile) || changed
      end
      if @client.available?("wikidata") && @client.available?("wikipedia") && profile.biography_fresh? && profile.biography_due?
        changed = enrich_biography(identity, profile) || changed
      end
      imported += 1 if changed
    end
    imported
  rescue CatalogLookupBudget::Deferred, CatalogMetadataClient::Unavailable
    imported
  end

  def self.valid_retry_qids?(qids)
    qids.is_a?(Array) && qids.size.between?(1, MAX_RETRY_PEOPLE) && qids.uniq == qids && qids.all? do |qid|
      ScreenPersonIdentity.parse("provider" => "wikidata", "id" => qid)
    end
  end

  # One explicit recovery for profiles affected by the old thumbnail-host
  # rejection. A durable marker prevents repeated operator refreshes; existing
  # biography and its original checked_at are never rewritten from Wikidata.
  def retry_portraits(qids, version: CatalogPersonProfile::PORTRAIT_RETRY_VERSION)
    raise ArgumentError, "Invalid portrait retry QIDs" unless self.class.valid_retry_qids?(qids)
    raise ArgumentError, "Invalid portrait retry version" unless CatalogPersonProfile::PORTRAIT_RETRY_VERSIONS.include?(version)
    prior_version = case version
    when CatalogPersonProfile::PORTRAIT_TRACKER_RETRY_VERSION then CatalogPersonProfile::PORTRAIT_RETRY_VERSION
    when CatalogPersonProfile::PORTRAIT_UNSCALED_RETRY_VERSION then CatalogPersonProfile::PORTRAIT_TRACKER_RETRY_VERSION
    end
    result = { attempted: 0, recovered: 0, skipped: 0, stopped: false }
    eligible = CatalogPeople.new(items: MediaItem.in_source(@source), collections: CatalogGroup.in_source(@source)).featured_directors.map(&:identity)
    qids.each do |qid|
      identity = eligible.find { |person| person.id == qid }
      cache = identity && @cache_factory.call(identity)
      profile = cache&.details
      unless cache && cache.biography_fresh?(profile) && !profile["portrait"] && !profile["portrait_file"] && profile["portrait_retry_version"] == prior_version
        result[:skipped] += 1
        next
      end
      unless @client.available?("wikidata")
        result[:stopped] = true
        break
      end
      at = Time.at(profile.fetch("checked_at"))
      next unless cache.store(profile.merge("portrait_retry_version" => version), at: at)
      result[:attempted] += 1
      data = entity_data(qid, "claims")
      filenames = claims(data, "P18").grep(String).uniq if data
      next unless filenames&.one? && CatalogPersonProfile.valid_filename?(filenames.first)
      pending = cache.details.merge("portrait_file" => filenames.first, "portrait_retry_at" => 1.day.from_now.to_i)
      next unless cache.store(pending, at: at)
      refresh_portrait(cache, cache.details, propagate_failure: true)
      result[:recovered] += 1 if cache.portrait
    end
    result
  rescue CatalogLookupBudget::Deferred, CatalogMetadataClient::Unavailable
    result.merge(stopped: true)
  end

  def import(identity)
    return false unless identity&.provider == "wikidata" && ScreenPersonIdentity.parse(identity.attributes) == identity
    cache = @cache_factory.call(identity)
    profile = cache.details
    if cache.biography_fresh?(profile) && profile["portrait_file"] && profile["portrait_retry_at"] <= Time.current.to_i
      return refresh_portrait(cache, profile)
    end
    data = entity_data(identity.id, "descriptions|claims")
    return false unless data
    descriptions = if data["descriptions"].is_a?(Hash)
      %w[es en].filter_map do |language|
        description = data["descriptions"][language]
        text = plain(description["value"], 180) if description.is_a?(Hash)
        [language, text] if text
      end.to_h
    else
      profile.fetch("descriptions", {})
    end
    verified = CatalogPersonIdentityFacts.from(data, identity: identity)
    facts = profile.slice("biographies", "biography_checked_at", "identity_facts", "identity_facts_checked_at", "portrait_retry_version", "citizenships", "citizenship_flags", "citizenship_flag_checked_at").merge("descriptions" => descriptions)
    if verified
      # Clear previous citizenship labels immediately if the current P27 set
      # changed or is empty, before any subsequent provider request can defer.
      facts = with_identity_facts(facts, verified)
    elsif !profile.key?("identity_facts")
      facts["citizenships"] = {}
    end
    filenames = verified ? claims(data, "P18").grep(String).uniq : []
    if filenames.one? && CatalogPersonProfile.valid_filename?(filenames.first)
      facts["portrait_file"] = filenames.first
      facts["portrait_retry_at"] = 1.day.from_now.to_i
      facts["portrait"] = profile["portrait"] if profile.dig("portrait", "file") == filenames.first && cache.portrait(profile)
    elsif !verified
      # An invalid claims payload is not evidence of a changed photograph.
      facts.merge!(profile.slice("portrait", "portrait_file", "portrait_retry_at"))
    end
    return false unless cache.store(facts)
    ids = Array(verified&.fetch("citizenship_qids", nil))
    if ids.any?
      updated = with_citizenship_flags(cache.details, country_entities(ids))
      return false unless cache.store(updated, at: Time.at(cache.details.fetch("checked_at")))
    end
    current = cache.details
    return true unless verified && current["portrait_file"]
    refresh_portrait(cache, current)
  end

  def enrich_identity_facts(identity, cache)
    profile = cache.details
    return false unless cache.biography_fresh?(profile) && cache.identity_facts_due?(profile)
    data = entity_data(identity.id, "claims")
    verified = CatalogPersonIdentityFacts.from(data, identity: identity)
    return false unless verified
    cache.store(with_identity_facts(profile, verified), at: Time.at(profile.fetch("checked_at")))
  end

  def enrich_citizenship_flags(cache)
    profile = cache.details
    return false unless !cache.identity_facts_due?(profile) && cache.citizenship_flag_due?(profile)
    ids = profile.dig("identity_facts", "citizenship_qids")
    updated = with_citizenship_flags(profile, country_entities(ids))
    return false if updated == profile
    cache.store(updated, at: Time.at(profile.fetch("checked_at")))
  end

  def with_identity_facts(profile, verified)
    ids = Array(verified["citizenship_qids"])
    retained_names = profile.fetch("citizenships", {}).transform_values { |countries| countries.select { |country| ids.include?(country.fetch("qid")) } }
    updated = profile.merge("identity_facts" => verified, "identity_facts_checked_at" => Time.current.to_i, "citizenships" => retained_names)
    if profile.dig("identity_facts", "citizenship_qids") != verified["citizenship_qids"] || ids.empty?
      updated = updated.except("citizenship_flags", "citizenship_flag_checked_at")
    end
    updated
  end

  def with_citizenship_flags(profile, entities)
    ids = Array(profile.dig("identity_facts", "citizenship_qids"))
    return profile unless ids.any? && entities.is_a?(Hash)
    previous = Array(profile["citizenship_flags"]).index_by { |flag| flag.fetch("qid") }
    complete = true
    flags = ids.filter_map do |qid|
      entity = entities[qid]
      unless entity.is_a?(Hash) && entity["id"] == qid && (entity.key?("missing") || entity["claims"].is_a?(Hash))
        complete = false
        next previous[qid]
      end
      CatalogPersonIdentityFacts.flag_from(entity, qid: qid)
    end
    # A malformed or duplicated code never becomes a second flag.
    flags = flags.group_by { |flag| flag.fetch("code") }.values.filter_map { |matches| matches.first if matches.one? }
      .sort_by { |flag| [flag.fetch("code"), flag.fetch("qid")] }
    updated = profile.merge("citizenship_flags" => flags)
    if complete
      updated["citizenship_flag_checked_at"] = Time.current.to_i
      names = country_names(ids, entities)
      # Refresh the citizenship labels only when every current identity has
      # a verified label. Partial country responses preserve previous facts.
      updated["citizenships"] = names if names.values.flatten.pluck("qid").uniq.sort == ids.sort
    end
    updated
  end

  def enrich_biography(identity, cache)
    profile = cache.details
    return false unless cache.biography_fresh?(profile) && cache.biography_due?(profile)
    result = CatalogPersonBiographyImport.new(@client).for(identity)
    return false unless result.complete || result.extracts.any?
    updated = profile.merge("biographies" => profile.fetch("biographies", {}).merge(result.extracts))
    updated["biography_checked_at"] = Time.current.to_i if result.complete
    cache.store(updated, at: Time.at(profile.fetch("checked_at")))
  end

  # The biography is durable before a separate Commons request. A temporary
  # outage keeps that data and any valid same-file portrait, and retries only
  # the portrait on a later ordinary daily run after the stored delay/cooldown.
  def refresh_portrait(cache, profile, propagate_failure: false)
    filename = profile.fetch("portrait_file")
    at = Time.at(profile.fetch("checked_at"))
    return false unless cache.store(profile.merge("portrait_retry_at" => 1.day.from_now.to_i), at: at)
    photo, image = portrait_for(filename)
    complete = profile.except("portrait_file", "portrait_retry_at", "portrait")
    complete["portrait"] = photo if photo && image
    cache.store(complete, image: image, at: at)
  rescue CatalogLookupBudget::Deferred, CatalogMetadataClient::Unavailable
    raise if propagate_failure
    true # Facts and a pending retry have already been committed.
  end

  private

  def entity_data(qid, props)
    response = @client.get(WIKIDATA, action: "wbgetentities", ids: qid, props: props, languages: "es|en", format: "json")
    return unless response.is_a?(Hash) && !response.key?("error") && response["entities"].is_a?(Hash)
    entity = response["entities"][qid]
    entity if entity.is_a?(Hash) && entity["id"] == qid && !entity.key?("missing")
  end

  def claims(data, property)
    rows = Array(data.dig("claims", property)).select { |row| row.is_a?(Hash) && %w[preferred normal].include?(row["rank"]) && row.dig("mainsnak", "snaktype") == "value" }
    rows = rows.select { |row| row["rank"] == "preferred" } if rows.any? { |row| row["rank"] == "preferred" }
    rows.filter_map { |row| row.dig("mainsnak", "datavalue", "value") }
  end

  def country_entities(ids)
    return {} if ids.empty?
    response = @client.get(WIKIDATA, action: "wbgetentities", ids: ids.join("|"), props: "labels|claims", languages: "es|en", format: "json")
    response.is_a?(Hash) && !response.key?("error") ? response["entities"] : nil
  end

  def country_names(ids, entities)
    return {} unless entities.is_a?(Hash) && ids.any?
    %w[es en].to_h do |language|
      [language, ids.filter_map do |id|
        entity = entities[id]
        next unless entity.is_a?(Hash) && entity["id"] == id
        label = entity["labels"].is_a?(Hash) ? entity["labels"][language] : nil
        name = plain(label["value"], 100) if label.is_a?(Hash)
        { "qid" => id, "name" => name } if name
      end]
    end
  end

  def portrait_for(filename)
    return unless CatalogPersonProfile.valid_filename?(filename)
    response = @client.get(COMMONS, action: "query", titles: "File:#{filename}", prop: "imageinfo", iiprop: "url|mime|extmetadata|size", iiurlwidth: 480, format: "json", formatversion: 2)
    pages = response&.dig("query", "pages")
    return unless pages.is_a?(Array) && pages.one?
    page = pages.first
    return unless page["title"].to_s.tr("_", " ") == "File:#{filename}".tr("_", " ") && page["ns"] == 6
    info = Array(page["imageinfo"]).first
    return unless info.is_a?(Hash) && %w[image/jpeg image/png].include?(info["mime"])
    meta = info.fetch("extmetadata", {})
    license = meta.dig("LicenseShortName", "value")
    author = plain(meta.dig("Artist", "value"), 220, html: true)
    return unless author && CatalogPersonProfile::LICENSES.key?(license) && meta.dig("Restrictions", "value").blank?
    link = meta.dig("LicenseUrl", "value").to_s
    canonical = CatalogPersonProfile::LICENSES.fetch(license)
    link_ok = if license == "CC BY 2.0"
      [canonical, canonical.delete_suffix("/")].include?(link)
    else
      link.sub(%r{\Ahttp://}, "https://") == canonical ||
        (license == "Public domain" && link.blank? && meta.dig("Copyrighted", "value") == "False")
    end
    return unless link_ok
    uri = commons_thumbnail(info["thumburl"], filename)
    unscaled = CommonsUnscaledImage.from_imageinfo(info, filename: filename) unless uri
    return unless uri || unscaled
    photo = { "author" => author, "license" => license, "file" => filename }
    image = if uri
      @portrait.render(@client.get_image(uri.to_s))
    else
      @portrait.render(@client.get_unscaled_image(unscaled), expected: unscaled)
    end
    [photo, image]
  rescue URI::InvalidURIError
    nil
  end

  def commons_thumbnail(url, filename)
    return unless url.is_a?(String)
    uri = URI.parse(url)
    if uri.query
      return unless uri.query.split("&", -1).sort == THUMBNAIL_TRACKERS

      uri.query = nil
    end
    uri if CommonsThumbnail.valid?(uri, filename: filename)
  rescue URI::InvalidURIError, ArgumentError
    nil
  end

  def plain(value, max, html: false)
    return unless value.is_a?(String)
    text = html ? ActionView::Base.full_sanitizer.sanitize(value) : value
    text = text.squish
    text if text.present? && text.length <= max && !text.match?(/[<>\p{Cc}]/)
  end
end
