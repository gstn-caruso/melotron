require "uri"

# Navigation is never a general redirect. Only a visible member of the local
# saga can carry its return context, and only read-only catalogue/detail
# routes may be the origin.
class SagaNavigation
  attr_reader :saga, :section, :origin, :member

  def initialize(saga:, section:, origin:, member: nil)
    @saga = saga
    @section = section if section.is_a?(String) && section.match?(/\A(?:series-(?:[1-9]\d*|unassigned)-season-(?:\d{1,5}|unknown)|ova|extra)\z/)
    @origin = self.class.safe_origin(origin)
    @member = member
  end

  def self.safe_origin(value)
    return unless value.is_a?(String) && value.bytesize <= 2048 && value.valid_encoding? &&
      value.start_with?("/") && !value.start_with?("//") && !value.match?(/[\\\p{Cc}]/)

    uri = URI.parse(value)
    return if uri.scheme || uri.host || uri.userinfo
    fields = URI.decode_www_form(uri.query.to_s)
    return if fields.any? { |key, _| %w[reproducir return_url saga seccion].include?(key) }

    if %w[/inicio /explorar /sagas].include?(uri.path)
      value
    elsif uri.path.match?(/\A\/(?:titulo|coleccion)\/[1-9]\d*\z/) &&
        fields.all? { |key, val| key == "temporada" && SeriesEpisodes.valid_section_key?(val) }
      value
    end
  rescue URI::InvalidURIError, ArgumentError
    nil
  end

  def self.for_item(item, params)
    id = params[:saga]
    return unless !item.audio? && id.is_a?(String) && id.match?(/\A[1-9]\d{0,17}\z/)

    from_member(item, params, id, media_item_id: item.id, role: %w[episode movie ova extra])
  end

  def self.for_series(series, params)
    id = params[:saga]
    return unless series.kind == "series" && id.is_a?(String) && id.match?(/\A[1-9]\d{0,17}\z/)

    from_member(series, params, id, media_collection_id: series.id, role: "series")
  end

  def self.from_member(entry, params, id, **identity)
    saga = CatalogSaga.in_source_key(entry.source_key).find_by(id: id)
    return unless saga

    member = saga.members.where(**identity).where.not(decision: "excluded").first
    return unless member && entry.available?

    navigation = new(saga: saga, section: params[:seccion], origin: params[:return_url], member: member)
    entry.is_a?(MediaItem) ? navigation.for_destination(entry) : navigation
  end
  private_class_method :from_member

  # Translate the saga selector to a series selector only for that series.
  # A real choice in the metadata page overrides this initial selection.
  def series_section(series)
    return section if SeriesEpisodes::EXTRA_ROLES.include?(section)

    section&.delete_prefix("series-#{series.id}-season-") if section&.start_with?("series-#{series.id}-season-")
  end

  def with_series_rows(rows)
    target = rows.lazy.filter_map { |row| for_destination(row.entry) }.first
    return self unless target

    new_context(section: target.section, member: member)
  end

  # A contextual link may target a different season (including the player's
  # episode picker). Verify membership and derive its actual section instead
  # of trusting the section in the incoming URL.
  def for_destination(entry)
    id = case entry
    when MediaItem then entry.id
    when Integer then entry
    end
    destination = visible_items[id]
    return unless destination

    new_context(section: section_for(destination), member: destination)
  end

  private def new_context(section:, member:)
    self.class.new(saga: saga, section: section, origin: origin, member: member)
  end

  private def visible_items
    @visible_items ||= saga.visible_members.select(&:media_item_id).index_by(&:media_item_id)
  end

  private def section_for(destination)
    case destination.role
    when "movie" then section
    when "ova", "extra" then destination.role
    when "episode"
      entry = destination.entry
      return "series-#{entry.media_collection_id || 'unassigned'}-season-#{entry.season}" if entry.season

      # When numbering is absent, use the same verified persisted positions
      # (and conflict handling) as the saga's episode selector.
      @episode_sections ||= SagaEpisodeSections.new(members: saga.visible_members, progress: {}, requested: nil)
      @episode_sections.sections.find { |candidate| candidate.cards.any? { |card| card.entry.id == entry.id } }&.key
    end
  end

  def saga_params
    { seccion: section, return_url: origin }.compact
  end

  def item_params
    { saga: saga.id, **saga_params }
  end

  def return_path(routes)
    anchor = if member&.role == "movie"
      ActionView::RecordIdentifier.dom_id(member.media_item, "saga-movie")
    elsif member&.role == "series"
      "saga-episode-section" if section
    elsif member && section
      "episode-#{member.media_item_id}"
    end
    routes.catalog_saga_path(saga, **saga_params, anchor: anchor)
  end
end
