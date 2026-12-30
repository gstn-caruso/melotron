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

  def initialize(entry, locale:, poster_snapshot: nil)
    @entry, @locale = entry, locale.to_s
    @poster_snapshot = poster_snapshot
  end

  def poster_identity(reference)
    representative = if entry.is_a?(CatalogSaga)
      entry.visible_members.find { |member| member.reference == reference }&.entry
    elsif reference == self.reference
      entry
    end
    return unless representative && representative.kind.in?(%w[movie series])

    choice = entry.is_a?(CatalogSaga) ? [entry.manual_cover_reference, entry.cover_reference] : nil
    digest([identity_digest, choice, reference, work_identity(representative),
      representative.manual_metadata["artwork"], representative.artwork_path])
  end

  def poster_snapshot
    snapshot = @poster_snapshot
    return unless %w[movie saga].include?(kind) && snapshot.is_a?(Hash) && snapshot.keys.sort == %w[digest identity palette reference version] &&
      snapshot["digest"].to_s.match?(/\A[0-9a-f]{64}\z/) &&
      snapshot["version"] == CatalogPosterPalette::VERSION && snapshot["identity"].present? && snapshot["identity"] == poster_identity(snapshot["reference"]) &&
      COVER_CHOICES.fetch("palette").include?(snapshot["palette"])

    snapshot
  end
  attr_reader :entry, :locale

  def supported?
    LOCALES.include?(locale) && self.class.reference(entry).present? && title.present? &&
      (entry.is_a?(CatalogSaga) ? entry.qualified? : entry.available? && kind.present? &&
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
    if poster_snapshot
      digest([identity_digest, locale, inventory, poster_snapshot, "work-background-v2"])
    else
      digest([identity_digest, locale, inventory, "work-cover-v1"])
    end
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
      if poster_snapshot
        result["poster_palette"] = poster_snapshot["palette"]
        result["background_templates"] = CatalogBackgroundStyle.templates_for(entry)
      end
      result.compact
    end
  end

  def self.normalize(response, published: false)
    return unless response.is_a?(Hash) && VARIANTS.include?(response["overview_variant"])
    keys = %w[cover overview_variant]
    if response.key?("background")
      keys << "background"
      background = response["background"]
      allowed = %w[palette template]
      allowed += %w[poster_digest poster_identity] if published
      return unless background.is_a?(Hash) && background.keys.to_set == allowed.to_set &&
        CatalogBackgroundStyle::TEMPLATES.include?(background["template"]) &&
        COVER_CHOICES.fetch("palette").include?(background["palette"]) &&
        (!published || %w[poster_digest poster_identity].all? { |key| background[key].to_s.match?(/\A[0-9a-f]{64}\z/) })
    end
    return unless response.keys.to_set == keys.to_set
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
