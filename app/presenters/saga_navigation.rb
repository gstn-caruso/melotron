require "uri"

# Navigation is never a general redirect. Only a visible member of the local
# saga can carry its return context, and only read-only catalogue/detail
# routes may be the origin.
class SagaNavigation
  attr_reader :saga, :section, :origin, :member, :origin_section

  def initialize(saga:, section:, origin:, member: nil, origin_section: nil, members: nil, hidden_ids: [])
    @saga = saga
    @section = section if SagaEpisodeSections.valid_key?(section)
    @origin = self.class.safe_origin(origin)
    @origin_section = origin_section if editorial_home_origin? && origin_section.is_a?(String) &&
      origin_section.bytesize <= 120 && origin_section.ascii_only? && origin_section.match?(/\A(?:home|carpeta-[a-z0-9-]+)\z/)
    @member = member
    @visible_members = members
    @hidden_ids = hidden_ids
  end

  def self.safe_origin(value)
    return unless value.is_a?(String) && value.bytesize <= 2048 && value.valid_encoding? &&
      value.start_with?("/") && !value.start_with?("//") && !value.match?(/[\\\p{Cc}]/)

    uri = URI.parse(value)
    return if uri.scheme || uri.host || uri.userinfo
    fields = URI.decode_www_form(uri.query.to_s)
    return if fields.any? { |key, _| %w[reproducir return_url saga seccion nav_section].include?(key) }

    if %w[/inicio /explorar /sagas].include?(uri.path)
      value
    elsif uri.path.match?(/\A\/(?:titulo|coleccion)\/[1-9]\d*\z/) &&
        fields.all? { |key, val| key == "temporada" && SeriesEpisodes.valid_section_key?(val) }
      value
    elsif uri.path.start_with?("/series/") && SeriesSlug.valid?(uri.path.delete_prefix("/series/")) &&
        fields.all? { |key, val| key == "temporada" && SeriesEpisodes.valid_section_key?(val) }
      value
    elsif uri.path.start_with?("/peliculas/") && MovieSlug.valid?(uri.path.delete_prefix("/peliculas/")) && fields.empty?
      value
    end
  rescue URI::InvalidURIError, ArgumentError
    nil
  end

  def self.for_item(item, params, hidden_ids: [])
    id = params[:saga]
    return unless !item.audio? && id.is_a?(String) && id.match?(/\A[1-9]\d{0,17}\z/)

    from_member(item, params, id, hidden_ids: hidden_ids, media_item_id: item.id, role: %w[episode movie ova extra])
  end

  def self.for_series(series, params, hidden_ids: [])
    id = params[:saga]
    return unless series.kind == "series" && id.is_a?(String) && id.match?(/\A[1-9]\d{0,17}\z/)

    from_member(series, params, id, hidden_ids: hidden_ids, media_collection_id: series.id, role: "series")
  end

  def self.from_member(entry, params, id, hidden_ids:, **identity)
    saga = CatalogSaga.in_source_key(entry.source_key).find_by(id: id)
    return unless saga&.qualified?

    member = saga.members.where(**identity).where.not(decision: "excluded").first
    return unless member && entry.available?

    navigation = new(saga: saga, section: params[:seccion], origin: params[:return_url], member: member, origin_section: params[:nav_section], hidden_ids: hidden_ids)
    entry.is_a?(MediaItem) ? navigation.for_destination(entry) : navigation
  end
  private_class_method :from_member

  # Translate the saga selector to a series selector only for that series.
  # A real choice in the metadata page overrides this initial selection.
  def series_section(series)
    SagaEpisodeSections.series_section(section, series.id)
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

  def visible_members
    @visible_members ||= saga.visible_members
  end

  private def editorial_home_origin?
    return false unless origin

    uri = URI.parse(origin)
    fields = URI.decode_www_form(uri.query.to_s).to_h
    category = fields["categoria"]
    uri.path == "/inicio" && !fields.key?("tipo") && !fields.key?("carpeta") && category.present? && category != HomeCatalog::ALL_KEY && !category.start_with?("carpeta-")
  end

  private def new_context(section:, member:)
    self.class.new(saga: saga, section: section, origin: origin, member: member, origin_section: origin_section, members: @visible_members, hidden_ids: @hidden_ids)
  end

  private def visible_items
    @visible_items ||= visible_members.select(&:media_item_id).index_by(&:media_item_id)
  end

  private def section_for(destination)
    return section if destination.role == "movie"

    if (series = declared_series_for(destination))
      real_section = declared_sections(series)[destination.media_item_id]
      return SagaEpisodeSections.section_key(series.id, real_section) if real_section
    end

    SagaEpisodeSections.member_key(destination) do
      @episode_sections ||= SagaEpisodeSections.new(members: visible_members, progress: {}, requested: nil)
    end
  end

  private def declared_series_for(destination)
    parent_id = destination.media_item&.media_collection_id
    return unless parent_id

    visible_members.find { |candidate| candidate.role == "series" && candidate.media_collection_id == parent_id && candidate.entry.declared_release? }&.entry
  end

  # A declared release contains regular chapters even though the original
  # saga role remains OVA for provenance. Derive its actual series section
  # from the same catalogue projection as the series ficha.
  private def declared_sections(series)
    @declared_sections ||= {}
    @declared_sections[series.id] ||= begin
      entries = series.available_items.where.not(id: @hidden_ids.to_a).includes(:file_metadata, :imdb_title_match, :imdb_match_decisions, media_collection: :imdb_match_decisions).load
      episodes = SeriesEpisodes.new(series, entries: entries, progress: {},
        ratings: ImdbEpisodeRatings.new(series, entries), requested: nil)
      episodes.sections.each_with_object({}) do |(key, cards), map|
        cards.each { |card| map[card.entry.id] = key }
      end
    end
  end

  def saga_params
    { seccion: section, return_url: origin, nav_section: origin_section }.compact
  end

  def item_params
    { saga: saga.id, **saga_params }
  end

  def return_path(routes)
    if (series = owning_series)
      # Chapters and bonus material belonging to a series return to its
      # actual episode list, not to a duplicate list inside the saga.
      season = SagaEpisodeSections.series_section(section, series.id)
      return routes.media_collection_path(series, **item_params.except(:seccion),
        temporada: season, anchor: "episode-#{member.media_item_id}")
    end

    anchor = case member&.role
    when "movie" then ActionView::RecordIdentifier.dom_id(member.media_item, "saga-movie")
    when "series" then ActionView::RecordIdentifier.dom_id(member.media_collection, "saga-series")
    when "ova", "extra", "episode" then ActionView::RecordIdentifier.dom_id(member.media_item, "saga-supplementary")
    end
    routes.catalog_saga_path(saga, **saga_params.except(:seccion), anchor: anchor)
  end

  private def owning_series
    return unless member && member.role.in?(SagaEpisodeSections::ROLES)

    series_id = member.media_item&.media_collection_id
    return unless series_id

    visible_members.find { |candidate| candidate.role == "series" && candidate.media_collection_id == series_id }&.entry
  end
end
