# The series page has a stable local season selection and never needs to probe
# media files. Verified IMDb positions may fill absent local numbering or titles.
class SeriesEpisodes
  UNKNOWN = "unknown"
  EXTRA_ROLES = %w[ova extra].freeze

  attr_reader :seasons, :sections, :selected, :rows, :extras, :play_entry, :total

  def initialize(series, entries:, progress:, ratings:, requested:)
    @series = series
    @progress = progress
    verified = ratings.seasons.flat_map(&:episodes).select(&:imdb_id).index_by { |episode| episode.entry.id }
    roles = extra_roles(entries)
    @extras = []
    @seasons = {}
    if entries.any? { |entry| entry.catalog_metadata_snapshot.source("public_identity").present? }
      public_parent = CatalogPublicIdentity.reference(series)
      public_parent_imdb = CatalogPublicIdentity.imdb_reference(series)
    end
    entries.each do |entry|
      card = Episode.new(entry, progress[entry.id], verified[entry.id], public_parent: public_parent, public_parent_imdb: public_parent_imdb)
      if (role = roles[entry.id] || folder_role(entry))
        @extras << [role, card]
      elsif entry.kind == "episode"
        (@seasons[card.season_key] ||= []) << card
      end
    end
    @seasons = @seasons.sort_by { |key, _| key == UNKNOWN ? Float::INFINITY : key.to_i }.to_h
    @seasons.transform_values! { |cards| cards.sort_by { |card| card.number || Float::INFINITY } }
    @total = @seasons.values.sum(&:size)
    @sections = @seasons.dup
    EXTRA_ROLES.each do |role|
      cards = @extras.filter_map { |kind, card| card if kind == role }
      @sections[role] = cards if cards.any?
    end
    @selected = requested.presence_in(@sections.keys) || default_season || @sections.keys.first
    @rows = @sections.fetch(@selected, [])
    @play_entry = next_card(@rows)
  end

  def continuation?
    return false unless @play_entry
    return true if @play_entry.resumable?
    return false if @play_entry.watched?

    cards = EXTRA_ROLES.include?(@selected) ? @rows : @seasons.values.flatten
    cards.any?(&:watched?)
  end

  def self.section_context(entry, section)
    section && section != (entry.season&.to_s || UNKNOWN) ? { temporada: section } : {}
  end

  def section_label(key)
    return I18n.t("series_episodes.chapters") if @series.declared_release? && key == UNKNOWN
    self.class.section_label(key)
  end

  def self.valid_section_key?(key)
    key.is_a?(String) && (key == UNKNOWN || EXTRA_ROLES.include?(key) || key.match?(/\A\d{1,5}\z/))
  end

  def self.section_label(key)
    case key
    when UNKNOWN then I18n.t("sagas.unknown_season")
    when "0" then I18n.t("series_episodes.specials")
    when *EXTRA_ROLES then I18n.t("sagas.roles.#{key}")
    else I18n.t("catalog.season", number: key)
    end
  end

  private

  def extra_roles(entries)
    return {} if @series.declared_release?

    saga_ids = CatalogSaga.in_source_key(@series.source_key).joins(:members)
      .where(catalog_saga_members: { media_collection_id: @series.id }).where.not(catalog_saga_members: { decision: "excluded" }).select(:id)
    CatalogSagaMember.where(catalog_saga_id: saga_ids, media_item_id: entries.map(&:id), role: EXTRA_ROLES)
      .where.not(decision: "excluded").pluck(:media_item_id, :role).to_h
  end

  def folder_role(entry)
    # In a declared release these explicitly selected files are the work's
    # own chapters, even when the filename starts with its distribution type.
    return if @series.declared_release?

    root = "#{@series.relative_path}/"
    return unless entry.relative_path.start_with?(root)

    folders = entry.relative_path.delete_prefix(root).split("/")[0...-1].map { |part| MediaText.normalize(part) }
    return "ova" if (folders & CatalogSagaDiscovery::OVA_FOLDERS).any?
    return "extra" if (folders & CatalogSagaDiscovery::EXTRA_FOLDERS).any?

    # Some indexed series use explicit names rather than separate folders.
    # Never reclassify a normally numbered episode from a word in its title.
    return if entry.season || entry.episode

    title = MediaText.normalize(entry.title)
    return "ova" if title.match?(/\A(?:ova|oad|ona)(?:\s|\z)/)
    "extra" if title.match?(/\A(?:opening|ending)(?:\s|\z)/)
  end

  def default_season
    continuing = @seasons.values.flatten.select(&:continuing?).max_by { |card| card.activity.played_at || Time.at(0) }
    return continuing.season_key if continuing

    regular = @seasons.keys.select { |key| key != UNKNOWN && key.to_i.positive? }
    regular.find { |key| @seasons[key].any? { |card| !card.watched? } } ||
      regular.first || @seasons.keys.first
  end

  def next_card(cards)
    cards.select(&:continuing?).max_by { |card| card.activity.played_at || Time.at(0) } ||
      cards.find { |card| !card.watched? } || cards.first
  end

  class Episode
    attr_reader :entry, :activity

    def initialize(entry, activity, verified, public_parent: nil, public_parent_imdb: nil)
      @public_parent = public_parent
      @public_parent_imdb = public_parent_imdb
      @entry = entry
      @activity = activity
      @verified = verified
    end

    def season_key
      (entry.season || @verified&.season)&.to_s || UNKNOWN
    end

    def number
      entry.episode || @verified&.number
    end

    def meaningful_title
      title = entry.display_title
      return title if entry.manual_metadata.key?("title") || !generic?(title)

      primary = imdb_metadata["primary_title"].presence || public_metadata["primary_title"]
      primary if primary.present? && !generic?(primary)
    end

    def label
      title = meaningful_title
      return title || entry.display_title unless number
      return title if title && (generic?(title) || already_numbered?(title))
      return I18n.t("series_episodes.number", number: number) unless title

      "#{number}. #{title}"
    end

    def synopsis
      entry.display_synopsis&.fetch("text", nil) || public_metadata["description"]
    end

    def duration_minutes
      saved = entry.file_metadata
      if saved&.current_for?(entry)
        seconds = Float(saved.data.dig("format", "duration"), exception: false)
        return [(seconds / 60).round, 1].max if seconds&.finite? && seconds.positive?
      end
      minutes = imdb_metadata["runtime_minutes"]
      minutes if minutes.is_a?(Integer) && minutes.positive?
    end

    def imdb_score = @verified&.rating

    def continuing? = activity&.continuing? || false
    def resumable? = activity&.resume_position.to_f.positive?
    def watched? = activity&.watched? || false

    private

    def public_metadata
      @public_metadata ||= CatalogPublicIdentity.current(entry, parent: @public_parent, parent_imdb: @public_parent_imdb) || {}
    end

    def imdb_metadata
      @imdb_metadata ||= @verified ? entry.imported_metadata.fetch("imdb", {}) : {}
    end

    def already_numbered?(title)
      # Preserve the actual local or provider title if it already leads with
      # this episode number; a different number can be part of the name.
      prefix = title.match(/\A\s*(?:(?:episodio|episode|cap[ií]tulo|chapter|ep\.?)\s*#?\s*)?(\d+)(?=\s*[-–—:._]|\s+\S|\z)/i)
      prefix && prefix[1].to_i == number
    end

    def generic?(title)
      normalized = MediaText.normalize(title).strip
      normalized.blank? || normalized.match?(/\A(?:(?:episodio|episode|capitulo|chapter|ep)\s*[#.: -]*\d+(?:\s+\d+)?|s\d+e\d+|\d+)\z/)
    end
  end
end
