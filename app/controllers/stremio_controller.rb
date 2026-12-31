class StremioController < ApplicationController
  before_action :load_addons
  rescue_from StremioTransport::Unavailable, with: :addon_unavailable

  def index
    @results = []
    @catalogs = []
    return if params[:addon].blank?

    @addon = active_addon(params[:addon])
    if StremioManifest::TYPES.include?(params[:tipo]) && StremioManifest::IMDB.match?(params[:imdb].to_s)
      return redirect_to stremio_title_path(@addon.id, params[:tipo], params[:imdb])
    end
    protocol = @addon.protocol
    @catalogs = protocol.manifest.catalogs
    return if params[:catalogo].blank?

    type, catalog = params[:catalogo].to_s.split(":", 2)
    @query = params[:q].to_s.first(100)
    @results = local_catalog.external_results(protocol.catalog(type, catalog, @query))
  end

  def show
    @addon = active_addon(params[:addon])
    @type = params[:type]
    @imdb = params[:imdb]
    if (local = local_catalog.find(@type, @imdb))
      return redirect_to @type == "movie" ? media_item_path(local) : media_collection_path(local), status: :see_other
    end
    @title = load_title
    @streams = []
    return if params[:fuente].blank?

    @stream_addon = active_addon(params[:fuente])
    @video_id = @type == "movie" ? @imdb : params[:episodio].to_s
    return head :not_found unless @video_id == @imdb || @video_id.start_with?("#{@imdb}:")

    origin = @stream_addon.video_origin
    if origin.present?
      @streams = @stream_addon.protocol.streams(@type, @video_id)
      secure_page(origin) if @streams.any?
    end
  end

  private

  def active_addon(id)
    raise ActiveRecord::RecordNotFound unless id.is_a?(String) && id.match?(/\A[1-9]\d{0,18}\z/)

    @addons.find(id)
  end

  def load_title
    title = metadata_from(@addon)
    return title if title

    cinemeta = @addons.find_by(manifest_url: "https://#{CinemetaIdentityLookup::HOST}/manifest.json")
    metadata_from(cinemeta) if cinemeta && cinemeta != @addon
  end

  def metadata_from(addon)
    addon.protocol.meta(@type, @imdb)
  rescue StremioTransport::Unavailable
    @unavailable = true
    nil
  end

  def local_catalog
    @local_catalog ||= StremioLocalCatalog.new(movies: visible_items.where(kind: "movie"), series: collections.where(kind: "series"))
  end

  def load_addons
    @addons = StremioAddon.active
    navigate_catalog(tab: "stremio")
    secure_page
  end

  def secure_page(origin = nil)
    media = ["'self'", origin].compact.join(" ")
    images = ["'self'", "data:"]
    if @addons.exists?(manifest_url: "https://#{CinemetaIdentityLookup::HOST}/manifest.json")
      images.concat(["https://#{CommercialPosters::POSTER_HOST}", "https://#{CommercialPosters::LIVE_POSTER_HOST}"])
    end
    response.set_header("Content-Security-Policy", "img-src #{images.join(" ")}; frame-src 'none'; media-src #{media}; object-src 'none'; base-uri 'self'")
    response.set_header("Referrer-Policy", "no-referrer")
  end

  def addon_unavailable
    @unavailable = true
    @results ||= []
    @catalogs ||= []
    @streams ||= []
    render action_name == "index" ? :index : :show, status: :bad_gateway
  end
end
