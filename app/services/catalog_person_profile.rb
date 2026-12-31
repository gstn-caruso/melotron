require "digest"
require "uri"

# A shared public biography, cached by exact Wikidata person identity.
# Reading the profile never talks to a provider or inspects library files.
class CatalogPersonProfile
  MAX_BYTES = 2.megabytes
  LICENSES = {
    "CC BY 4.0" => "https://creativecommons.org/licenses/by/4.0/",
    "CC BY-SA 4.0" => "https://creativecommons.org/licenses/by-sa/4.0/",
    "CC BY 2.0" => "https://creativecommons.org/licenses/by/2.0/",
    "CC BY 3.0" => "https://creativecommons.org/licenses/by/3.0/",
    "CC BY-SA 3.0" => "https://creativecommons.org/licenses/by-sa/3.0/",
    "CC0" => "https://creativecommons.org/publicdomain/zero/1.0/",
    "Public domain" => "https://creativecommons.org/publicdomain/mark/1.0/"
  }.freeze
  LOCALES = %w[es en].freeze
  MAX_MANIFEST = 16.kilobytes
  PORTRAIT_RETRY_VERSION = "thumb-host-v1".freeze
  PORTRAIT_TRACKER_RETRY_VERSION = "thumb-query-v2".freeze
  PORTRAIT_UNSCALED_RETRY_VERSION = "unscaled-license-v3".freeze
  PORTRAIT_RETRY_VERSIONS = [PORTRAIT_RETRY_VERSION, PORTRAIT_TRACKER_RETRY_VERSION, PORTRAIT_UNSCALED_RETRY_VERSION].freeze

  def initialize(identity, root: Rails.root.join("storage", "person-profiles"))
    @identity = identity
    @cache = CatalogPersonCache.new(root.join(identity.id)) if valid_identity?
  end

  def details
    bytes = @cache&.read("profile.json", MAX_MANIFEST)
    return {} unless bytes
    data = JSON.parse(bytes)
    valid_manifest?(data) ? data : {}
  rescue JSON::ParserError, EncodingError
    {}
  end

  def description(data = details, locale: I18n.locale.to_s)
    data.dig("descriptions", locale) || data.dig("descriptions", "en")
  end

  def biography(data = details, locale: I18n.locale.to_s)
    language = [locale, "es", "en"].uniq.find { |code| data.dig("biographies", code) }
    data.dig("biographies", language)&.merge("language" => language) if language
  end

  def biography_url(extract)
    "https://#{extract.fetch('language')}.wikipedia.org/w/index.php?oldid=#{extract.fetch('revision')}"
  end

  def biography_due?(data = details, at: Time.current)
    data["biography_checked_at"].to_i <= (at - 90.days).to_i
  end

  def native_name(data = details)
    data.dig("identity_facts", "native_name", "text")
  end

  def native_name_language(data = details)
    data.dig("identity_facts", "native_name", "language")
  end

  def life_dates(data = details)
    data.dig("identity_facts", "life_dates") || {}
  end

  def life_date(data = details, event:)
    date = life_dates(data)[event.to_s]
    return unless date
    case date.fetch("precision")
    when 11 then format("%02d/%02d/%04d", date.fetch("day"), date.fetch("month"), date.fetch("year"))
    when 10 then format("%02d/%04d", date.fetch("month"), date.fetch("year"))
    when 9 then date.fetch("year").to_s
    end
  end

  def identity_facts_due?(data = details, at: Time.current)
    data["identity_facts_checked_at"].to_i <= (at - 90.days).to_i
  end

  def native_label_due?(data = details)
    !data.dig("identity_facts", "native_name") && data["identity_facts_version"] != 2
  end

  def enrichment_priority
    data = details
    return 0 unless biography_fresh?(data)
    return 1 if !fresh? || biography_due?(data) || identity_facts_due?(data) || citizenship_flag_due?(data)
    2 if native_label_due?(data)
  end

  # A change of P27 invalidates only facts about citizenships no longer
  # current. Previously verified facts for retained QIDs remain useful.
  def with_identity_facts(profile, verified, native_label_complete: true)
    ids = Array(verified["citizenship_qids"])
    names = profile.fetch("citizenships", {}).transform_values { |countries| countries.select { |country| ids.include?(country.fetch("qid")) } }
    updated = profile.merge("identity_facts" => verified, "identity_facts_checked_at" => Time.current.to_i, "citizenships" => names)
    updated = native_label_complete ? updated.merge("identity_facts_version" => 2) : updated.except("identity_facts_version")
    if profile.dig("identity_facts", "citizenship_qids") != verified["citizenship_qids"] || ids.empty?
      updated = updated.except("citizenship_flag_checked_at")
      updated["citizenship_flags"] = Array(profile["citizenship_flags"]).select { |flag| ids.include?(flag.fetch("qid")) } if profile.key?("citizenship_flags")
    end
    updated
  end

  # Reconcile a possibly partial response independently for each current
  # country. An explicit missing entity is evidence of absence; omission
  # from a partial response is not.
  def with_citizenship_flags(profile, entities)
    ids = Array(profile.dig("identity_facts", "citizenship_qids"))
    return profile unless ids.any? && entities.is_a?(Hash)
    previous = Array(profile["citizenship_flags"]).index_by { |flag| flag.fetch("qid") }
    names = LOCALES.to_h { |locale| [locale, Array(profile.dig("citizenships", locale)).index_by { |country| country.fetch("qid") }.slice(*ids)] }
    complete = true
    flags = ids.filter_map do |qid|
      entity = entities[qid]
      unless entity.is_a?(Hash) && entity["id"] == qid
        complete = false
        next previous[qid]
      end
      if entity.key?("missing")
        names.each_value { |labels| labels.delete(qid) }
        next
      end
      if entity["labels"].is_a?(Hash)
        LOCALES.each do |locale|
          label = entity["labels"][locale]
          value = label["value"] if label.is_a?(Hash)
          if CatalogPersonIdentityFacts.flag_name?(value)
            names.fetch(locale)[qid] = { "qid" => qid, "name" => value }
          elsif label.nil?
            names.fetch(locale).delete(qid)
          else
            complete = false
          end
          value = nil
        end
      else
        complete = false
      end
      unless entity["claims"].is_a?(Hash) && entity["labels"].is_a?(Hash)
        complete = false
        next previous[qid]
      end
      CatalogPersonIdentityFacts.flag_from(entity, qid: qid)
    end
    flags = flags.group_by { |flag| flag.fetch("code") }.values.filter_map { |matches| matches.first if matches.one? }
      .sort_by { |flag| [flag.fetch("code"), flag.fetch("qid")] }
    updated = profile.merge("citizenship_flags" => flags, "citizenships" => names.transform_values(&:values))
    complete ? updated.merge("citizenship_flag_checked_at" => Time.current.to_i) : updated.except("citizenship_flag_checked_at")
  end

  def citizenship_flags(data = details, locale: I18n.locale.to_s)
    Array(data["citizenship_flags"]).filter_map do |flag|
      name = flag.dig("names", locale) || flag.dig("names", "es") || flag.dig("names", "en")
      { "code" => flag.fetch("code"), "name" => name } if name
    end
  end

  def citizenship_flag_due?(data = details, at: Time.current)
    Array(data.dig("identity_facts", "citizenship_qids")).any? && data["citizenship_flag_checked_at"].to_i <= (at - 90.days).to_i
  end

  def citizenships(data = details, locale: I18n.locale.to_s)
    labels = Array(data.dig("citizenships", locale).presence || data.dig("citizenships", "en"))
    if data.key?("identity_facts")
      current = Array(data.dig("identity_facts", "citizenship_qids"))
      labels = labels.select { |country| current.include?(country.fetch("qid")) }
    end
    labels.map { |country| country.fetch("name") }
  end

  def evidence_url
    "https://www.wikidata.org/wiki/#{@identity.id}" if @cache
  end

  def source_url(photo)
    "https://commons.wikimedia.org/wiki/File:#{URI.encode_www_form_component(photo.fetch('file').tr(' ', '_'))}"
  end

  def fresh?(at: Time.current)
    data = details
    biography_fresh?(data, at: at) && (!data["portrait_retry_at"] || data["portrait_retry_at"] > at.to_i)
  end

  def biography_fresh?(data = details, at: Time.current)
    data["checked_at"].to_i > (at - 90.days).to_i
  end

  def portrait(data = details)
    data["portrait"] if portrait_bytes(data)
  end

  # Verify and return bytes from the same descriptor, not a pathname to be
  # reopened by send_file. A replaced or corrupted cache fails closed.
  def portrait_bytes(data = details)
    photo = data["portrait"]
    return unless @cache && valid_photo?(photo)
    bytes = @cache.read("#{photo['digest']}.webp", MAX_BYTES)
    bytes if CatalogPersonPortrait.valid_webp?(bytes) && Digest::SHA256.hexdigest(bytes) == photo["digest"]
  end

  def store(data, image: nil, at: Time.current)
    return false unless @cache
    stored = data.merge("qid" => @identity.id, "checked_at" => at.to_i)
    if image
      return false unless CatalogPersonPortrait.valid_webp?(image) && stored["portrait"].is_a?(Hash)
      digest = Digest::SHA256.hexdigest(image)
      stored["portrait"] = stored.fetch("portrait").merge("digest" => digest)
      return false unless valid_manifest?(stored) && @cache.write("#{digest}.webp", image)
    end
    return false unless valid_manifest?(stored)
    bytes = stored.to_json
    bytes.bytesize <= MAX_MANIFEST && @cache.write("profile.json", bytes)
  end

  def self.valid_filename?(filename)
    filename.is_a?(String) && filename.length.between?(1, 240) && !filename.match?(/[\\\/\p{Cc}#?]/) && filename.match?(/\.(jpe?g|png)\z/i)
  end

  private

  def valid_identity?
    @identity&.provider == "wikidata" && ScreenPersonIdentity.parse(@identity.attributes) == @identity
  end

  def text?(value, limit)
    value.is_a?(String) && value.present? && value.length <= limit && !value.match?(/[<>\p{Cc}]/)
  end

  def qid?(value) = value.is_a?(String) && value.match?(/\AQ[1-9]\d{0,30}\z/)

  def localized?(value)
    value.is_a?(Hash) && (value.keys - LOCALES).empty? && value.values.all? { |item| yield(item) }
  end

  def valid_photo?(photo)
    photo.is_a?(Hash) && photo.keys.sort == %w[author digest file license] && LICENSES.key?(photo["license"]) &&
      photo["digest"].is_a?(String) && photo["digest"].match?(/\A[0-9a-f]{64}\z/) &&
      text?(photo["author"], 220) && self.class.valid_filename?(photo["file"])
  end

  def valid_manifest?(data)
    return false unless data.is_a?(Hash) && data["qid"] == @identity.id &&
      (data.keys - %w[qid checked_at descriptions citizenships portrait portrait_file portrait_retry_at portrait_retry_version biographies biography_checked_at identity_facts identity_facts_checked_at identity_facts_version citizenship_flags citizenship_flag_checked_at]).empty? &&
      data["checked_at"].is_a?(Integer) && data["checked_at"].positive? && data["checked_at"] <= 5.minutes.from_now.to_i
    return false unless localized?(data.fetch("descriptions", {})) { |text| text?(text, 180) } &&
      localized?(data.fetch("citizenships", {})) { |countries| countries.is_a?(Array) && countries.size <= 8 && countries.all? do |country|
        country.is_a?(Hash) && country.keys.sort == %w[name qid] && qid?(country["qid"]) && text?(country["name"], 100)
      end }
    if data.key?("biographies") || data.key?("biography_checked_at")
      if data.key?("biography_checked_at")
        return false unless data["biography_checked_at"].is_a?(Integer) && data["biography_checked_at"].positive? &&
          data["biography_checked_at"] <= 5.minutes.from_now.to_i
      end
      return false unless localized?(data["biographies"]) do |extract|
          extract.is_a?(Hash) && (extract.keys - %w[text card title revision]).empty? && text?(extract["text"], 400) &&
            text?(extract["title"], 250) && extract["revision"].is_a?(Integer) && extract["revision"].positive? &&
            (!extract.key?("card") || (text?(extract["card"], 200) && extract["text"].include?(extract["card"])))
        end
    end
    return false if data.key?("identity_facts_version") && (!data.key?("identity_facts") || data["identity_facts_version"] != 2)
    if data.key?("identity_facts") || data.key?("identity_facts_checked_at")
      checked = data["identity_facts_checked_at"]
      return false unless checked.is_a?(Integer) && checked.positive? && checked <= 5.minutes.from_now.to_i &&
        CatalogPersonIdentityFacts.valid?(data["identity_facts"])
    end
    if data.key?("citizenship_flags") || data.key?("citizenship_flag_checked_at")
      if data.key?("citizenship_flag_checked_at")
        checked = data["citizenship_flag_checked_at"]
        return false unless checked.is_a?(Integer) && checked.positive? && checked <= 5.minutes.from_now.to_i
      end
      flags = data["citizenship_flags"]
      ids = Array(data.dig("identity_facts", "citizenship_qids"))
      return false unless data.key?("identity_facts") && flags.is_a?(Array) && flags.size <= CatalogPersonIdentityFacts::MAX_CITIZENSHIPS &&
        flags.all? { |flag| CatalogPersonIdentityFacts.valid_flag?(flag) && ids.include?(flag["qid"]) } && flags.map { |flag| flag["qid"] }.uniq.size == flags.size && flags.map { |flag| flag["code"] }.uniq.size == flags.size
    end
    return false if data.key?("portrait") && !valid_photo?(data["portrait"])
    return false if data.key?("portrait_retry_version") && !PORTRAIT_RETRY_VERSIONS.include?(data["portrait_retry_version"])
    if data.key?("portrait_file") || data.key?("portrait_retry_at")
      return false unless self.class.valid_filename?(data["portrait_file"]) && data["portrait_retry_at"].is_a?(Integer) &&
        data["portrait_retry_at"].positive? && data["portrait_retry_at"] <= 2.days.from_now.to_i
      return false if data["portrait"] && data.dig("portrait", "file") != data["portrait_file"]
    end
    true
  end
end
