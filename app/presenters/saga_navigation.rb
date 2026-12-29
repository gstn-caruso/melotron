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

    new(saga: saga, section: params[:seccion], origin: params[:return_url], member: member)
  end
  private_class_method :from_member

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
    elsif member
      "episode-#{member.media_item_id}"
    end
    routes.catalog_saga_path(saga, **saga_params, anchor: anchor)
  end
end
