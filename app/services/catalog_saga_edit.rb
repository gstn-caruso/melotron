# Apply human decisions only to the current source's persisted works.
class CatalogSagaEdit
  class Invalid < StandardError; end
  MAX_TITLE = 180
  MAX_SUMMARY = CatalogSagaEditorialInput::SUMMARY_LIMIT

  def initialize(saga, params)
    @saga = saga
    @params = params
  end

  def save!
    @saga.with_lock do
      title = checked_text(@params[:title], MAX_TITLE)
      summary = checked_text(@params[:summary], MAX_SUMMARY)
      members = @saga.members.includes(:media_item, :media_collection).to_a
      excluded = Array(@params[:exclude]).map(&:to_s)
      raise Invalid, "Invalid member" unless (excluded - members.map(&:reference)).empty?

      if @params[:add_reference].present?
        add_member(@params[:add_reference], @params[:add_role])
        members = @saga.members.includes(:media_item, :media_collection).to_a
      end
      members.each do |member|
        decision = if excluded.include?(member.reference)
          "excluded"
        elsif member.decision == "excluded"
          "included"
        else
          member.decision
        end
        member.update!(decision: decision) if decision != member.decision
      end

      cover = @params[:cover].to_s.presence
      if cover
        member = members.find { |candidate| candidate.reference == cover && !excluded.include?(cover) }
        raise Invalid, "Invalid cover" unless member&.visible? && CatalogSagaArtwork.new(member.entry).route_params
      end
      @saga.update!(manual_title: title, manual_summary: summary, manual_cover_reference: cover)
      @saga.invalidate_generation!
      CatalogBackgroundRequests.notify(@saga)
    end
  end

  private

  def checked_text(value, limit)
    text = value.to_s.strip.presence
    raise Invalid, "Invalid text" if text && (text.length > limit || text.match?(/[<>\p{Cc}]/))

    text
  end

  def add_member(value, role)
    path = value.to_s.strip
    if path.start_with?("/peliculas/") && MovieSlug.valid?(path.delete_prefix("/peliculas/"))
      model = MediaItem
      entry = model.in_source_key(@saga.source_key).find_by(kind: "movie", movie_slug: path.delete_prefix("/peliculas/"))
    elsif path.start_with?("/series/") && SeriesSlug.valid?(path.delete_prefix("/series/"))
      model = MediaCollection
      entry = model.in_source_key(@saga.source_key).find_by(kind: "series", series_slug: path.delete_prefix("/series/"))
    else
      match = path.match(%r{\A/(titulo|coleccion)/([1-9]\d*)\z})
      raise Invalid, "Invalid local link" unless match

      model = match[1] == "titulo" ? MediaItem : MediaCollection
      entry = model.in_source_key(@saga.source_key).find_by(id: match[2])
    end
    raise Invalid, "Invalid role or entry" unless entry && CatalogSagaMember.role_allowed?(role, entry)

    attributes = model == MediaItem ? { media_item_id: entry.id } : { media_collection_id: entry.id }
    member = @saga.members.find_or_initialize_by(attributes)
    member.update!(role: role, evidence: "manual", decision: "included")
  end
end
