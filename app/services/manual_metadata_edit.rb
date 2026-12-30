require "digest"

class ManualMetadataEdit
  FIELD_NAMES = %w[title year synopsis genres countries].freeze
  SCREEN_CREDITS = %w[director cast].freeze
  MUSIC_CREDITS = %w[artist performer composer conductor arranger producer].freeze
  ARRAY_FIELDS = %w[genres countries].freeze
  MAX_LINES = 40
  attr_reader :entry, :errors, :values, :original_values, :resets, :baseline

  def initialize(entry, params: nil)
    @entry = entry
    @errors = []
    @resets = Array(params&.fetch("reset", [])).select { |field| (fields + ["artwork"]).include?(field) }
    @values = initial_values
    @original_values = initial_values(original: true)
    if params
      @submitted_fields = params.keys & fields
      @values.merge!(params.slice(*fields).to_h.transform_values { |value| value.is_a?(String) ? normalize_newlines(value) : "" })
      @baseline = params["baseline"]
    else
      @baseline = verifier.generate(snapshot, purpose: "manual-metadata", expires_in: 2.hours)
    end
    @upload = params&.fetch("artwork", nil)
  end

  def fields
    FIELD_NAMES + credit_fields
  end

  def credit_fields
    entry.kind == "album" ? MUSIC_CREDITS : SCREEN_CREDITS
  end

  def overridden?(field)
    credit_fields.include?(field) ? entry.manual_metadata.fetch("credits", {}).key?(field) : entry.manual_metadata.key?(field)
  end

  def save
    previous = verifier.verified(baseline, purpose: "manual-metadata") if baseline.is_a?(String)
    return conflict unless current_baseline?(previous)

    document = entry.manual_metadata.deep_dup
    fields.each do |field|
      if resets.include?(field)
        remove(document, field)
      elsif @submitted_fields.include?(field) && digest(values.fetch(field)) != previous.fetch("fields").fetch(field)
        value = validated_value(field, values.fetch(field))
        add(document, field, value) if value
      end
    end
    return false if errors.any?

    if resets.include?("artwork")
      document.delete("artwork")
    elsif @upload.present?
      document["artwork"] = ManualArtwork.new(entry).store(@upload)
    end

    saved = entry.with_current_catalog_lock do
      return conflict unless entry.available? && current_baseline?(previous)

      if document != entry.manual_metadata
        artwork_changed = document["artwork"] != entry.manual_metadata["artwork"]
        synopsis_changed = document["synopsis"] != entry.manual_metadata["synopsis"]
        entry.store_manual_metadata!(document)
        PreparePosterPaletteJob.notify(entry) if artwork_changed
        PrepareBriefSynopsisJob.notify(entry) if synopsis_changed
        CatalogBackgroundRequests.notify(entry)
        CatalogDescriptionsPolicy.notify_source(entry.source_key) if entry.kind.in?(%w[movie series])
      end
      true
    end
    saved || conflict
  rescue ManualArtwork::Invalid
    errors << I18n.t("manual_metadata.invalid_artwork")
    false
  end

  private

  def initial_values(original: false)
    details = original ? entry.original_catalog_details : entry.catalog_details
    {
      "title" => original ? entry.title : entry.display_title,
      "year" => (original ? entry.year : entry.display_year).to_s,
      "synopsis" => (original ? entry.original_synopsis : entry.display_synopsis)&.fetch("text").to_s,
      "genres" => details.fetch(:genres).join("\n"),
      "countries" => details.fetch(:countries).join("\n")
    }.merge(credit_fields.to_h do |group|
      [group, details.fetch(:credits).fetch(group, []).map { |credit| [credit["name"], credit["role"].presence].compact.join(" | ") }.join("\n")]
    end).transform_values { |value| normalize_newlines(value.to_s) }
  end

  def validated_value(field, value)
    value = value.strip
    limit = field == "synopsis" ? 10_000 : 8_000
    return invalid(field) if value.length > limit || value.include?("\0")

    case field
    when "title"
      value.length.between?(1, 240) ? value : invalid(field)
    when "year"
      year = value.to_i if value.match?(/\A[0-9]{4}\z/)
      year && year.between?(1800, 2200) ? year : invalid(field)
    when "synopsis"
      value
    else
      lines = value.lines.map(&:strip).reject(&:empty?)
      return invalid(field) if lines.size > MAX_LINES || lines.any? { |line| line.length > 240 }

      if ARRAY_FIELDS.include?(field)
        lines.uniq { |line| MediaText.normalize(line) }
      else
        credits = lines.map do |line|
          name, role = line.split("|", 2).map(&:strip)
          return invalid(field) if name.blank? || name.length > 160 || role.to_s.length > 160

          { "name" => name, "role" => role.presence }.compact
        end
        credits.uniq
      end
    end
  end

  def invalid(field)
    errors << I18n.t("manual_metadata.invalid_field", field: I18n.t("manual_metadata.fields.#{field}"))
    nil
  end

  def add(document, field, value)
    if credit_fields.include?(field)
      document["credits"] ||= {}
      document["credits"][field] = value
    else
      document[field] = value
    end
  end

  def remove(document, field)
    if credit_fields.include?(field)
      document["credits"]&.delete(field)
      document.delete("credits") if document["credits"].blank?
    else
      document.delete(field)
    end
  end

  def identity
    [entry.class.table_name, entry.id, entry.source_key]
  end

  def revision
    digest(entry.manual_metadata.to_json)
  end

  # A path-stable index row can represent a replacement file. Do not let
  # a form captured for its previous source identity annotate the replacement.
  # Provider refreshes are deliberately not included: untouched fields can
  # continue to adopt newer provider values without losing human edits.
  def source_revision
    source = [entry.catalog_identity]
    source << MediaFileRevision.of(entry).artifact_key if entry.is_a?(MediaItem)
    digest(source.to_json)
  end

  def current_baseline?(previous)
    previous && previous["identity"] == identity && previous["revision"] == revision &&
      previous["source_revision"] == source_revision
  end

  def snapshot
    { "identity" => identity, "revision" => revision, "source_revision" => source_revision,
      "fields" => values.transform_values { |value| digest(value) } }
  end

  def verifier
    Rails.application.message_verifier("manual-catalog-metadata")
  end

  def digest(value)
    Digest::SHA256.hexdigest(value)
  end

  def normalize_newlines(value)
    value.gsub(/\r\n?/, "\n")
  end

  def conflict
    errors << I18n.t("manual_metadata.conflict")
    false
  end
end
