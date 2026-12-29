require "digest"

# The only data shared across profiles: persisted, bounded work metadata.
# Paths and identity digests are used locally, never sent to the model.
class CatalogWorkDesignInput
  MODELS = { "item" => MediaItem, "collection" => MediaCollection, "saga" => CatalogSaga }.freeze
  LOCALES = %w[es en].freeze
  VARIANTS = %w[compact editorial].freeze
  COVER_CHOICES = { "palette" => %w[dusk ocean forest amber mono burgundy],
    "motif" => %w[orbit stripes horizon mosaic waves], "typography" => %w[classic bold minimal] }.freeze
  REFERENCE = /\A(item|collection|saga):([1-9]\d{0,17})\z/

  def self.reference(entry)
    type = MODELS.key(entry.class)
    "#{type}:#{entry.id}" if type && entry.persisted?
  end

  def self.resolve(source_key, reference)
    match = REFERENCE.match(reference.to_s)
    return unless match

    entry = MODELS.fetch(match[1]).in_source_key(source_key).find_by(id: match[2])
    entry if entry && new(entry, locale: :es).supported?
  end

  def initialize(entry, locale:)
    @entry, @locale = entry, locale.to_s
  end

  attr_reader :entry, :locale

  def supported?
    LOCALES.include?(locale) && self.class.reference(entry).present? && title.present? &&
      (entry.is_a?(CatalogSaga) ? saga_members.any? : entry.available? && kind.present? &&
        (!entry.is_a?(MediaCollection) || representative.present?))
  end

  def reference = self.class.reference(entry)

  def kind
    return "saga" if entry.is_a?(CatalogSaga)
    return "concert" if entry.is_a?(MediaItem) && entry.kind == "video" && ConcertCatalog.category?(entry.category)
    entry.kind if (entry.is_a?(MediaItem) && %w[movie video].include?(entry.kind)) ||
      (entry.is_a?(MediaCollection) && %w[series album].include?(entry.kind))
  end

  def title
    bounded(entry.display_title, 250)
  end

  def year
    return if entry.is_a?(CatalogSaga)
    candidate = entry.display_year
    candidate if candidate.is_a?(Integer) && candidate.between?(1, 9999)
  end

  def identity_digest
    data = if entry.is_a?(CatalogSaga)
      [entry.title, entry.root_path, entry.metadata_identity, saga_members.map { |member| [member.reference, member.role, work_identity(member.entry)] }]
    else
      [work_identity(entry), (work_identity(representative) if entry.is_a?(MediaCollection) && representative)]
    end
    # A rendered cover contains the actual title/year. Do not keep an old
    # image when an explicit correction changes that visible label.
    digest([reference, data, title, year])
  end

  def signature
    digest([identity_digest, locale, inventory, "work-cover-v1"])
  end

  def inventory
    I18n.with_locale(locale) do
      result = { "title" => title, "year" => year, "kind" => kind }
      if entry.is_a?(CatalogSaga)
        result["works"] = saga_members.first(20).map do |member|
          { "title" => bounded(member.entry.display_title, 120), "kind" => member.role,
            "year" => member.entry.display_year }.compact
        end
        result["synopsis"] = bounded(entry.display_summary, 600)
      else
        result["synopsis"] = bounded(entry.display_synopsis&.fetch("text", nil), 600)
        result["genres"] = entry.catalog_genres.first(10).filter_map { |value| bounded(value, 60).presence }
        result["artist"] = bounded(entry.display_artist, 120)
      end
      result.compact
    end
  end

  def self.normalize(response)
    return unless response.is_a?(Hash) && response.keys.to_set == %w[cover overview_variant].to_set && VARIANTS.include?(response["overview_variant"])
    cover = response["cover"]
    return unless cover.is_a?(Hash) && cover.keys.to_set == COVER_CHOICES.keys.to_set &&
      COVER_CHOICES.all? { |key, choices| choices.include?(cover[key]) }
    response.deep_dup
  end

  private

  def representative
    return @representative if defined?(@representative)
    @representative = entry.representative
  end

  def saga_members
    @saga_members ||= entry.visible_members.reject { |member| %w[episode extra].include?(member.role) }.sort_by(&:reference)
  end

  def work_identity(work)
    revision = MediaFileRevision.of(work).artifact_key if work.is_a?(MediaItem)
    [work.catalog_identity, work.relative_path, work.catalog_imdb_id, revision]
  end

  def bounded(value, limit)
    value.to_s.scrub.gsub(/[\p{Cc}]/, " ").squish.first(limit).presence
  end

  def digest(value) = Digest::SHA256.hexdigest(value.to_json)
end
