# Present only a published design for the concrete work on this detail page.
# The generated image never replaces the original on disk or in the catalogue.
class CatalogWorkHeader
  attr_reader :variant, :cover_url, :original_url, :fallback_url

  def initialize(work:, cover_url:, routes:, original_entry: work, locale: I18n.locale)
    @cover_url = cover_url
    return unless work

    design = CatalogWorkDesign.published_for(work, locale: locale)
    return unless design

    @variant = design.published_payload.fetch("overview_variant")
    return unless design.cover_path_for(work)

    @fallback_url = cover_url
    @cover_url = routes.catalog_work_design_cover_path(design)
    @generated = true
    @original_url = known_original(original_entry, routes)
  end

  def generated? = @generated == true

  private

  # Index/cache evidence only. Never inspect media bytes or initiate a provider
  # lookup merely to decide whether there is another image to offer.
  def known_original(entry, routes)
    return unless entry

    options = CatalogSagaArtwork.new(entry).route_params || cached_artwork_params(entry)
    return unless options

    entry.is_a?(MediaCollection) ? routes.collection_art_path(entry, **options) : routes.media_art_path(entry, **options)
  end

  def cached_artwork_params(entry)
    item = entry.is_a?(MediaCollection) ? entry.representative : entry
    { cache: 1 } if item && MediaFiles.new(item).cached_artwork
  end
end
