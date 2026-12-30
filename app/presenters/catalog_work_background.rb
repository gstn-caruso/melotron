# A bounded presentation component: a cached design can select only known
# artwork and palette classes. Undesigned works retain their catalogue theme.
class CatalogWorkBackground
  TEMPLATES = { "neutral" => "neutral", "feudal_japan" => "feudal-japan", "digital_network" => "digital-network" }.freeze
  PALETTES = %w[dusk ocean forest amber mono burgundy].freeze

  def initialize(theme:, style: nil, kind: :movie, poster_entry: nil)
    @theme = theme
    @kind = %i[saga series extra].include?(kind) ? kind.to_s : "movie"
    @style = style
    @poster_entry = poster_entry
  end

  def classes
    if CachedPosterPalette.enabled?
      palette = CachedPosterPalette.new(@poster_entry).palette if @poster_entry
      @theme = "neutral"
      valid_style = TEMPLATES.key?(@style&.template) && PALETTES.include?(@style&.palette)
      @style = CatalogBackgroundStyle.new("neutral", palette) if palette && !valid_style
    end
    classes = ["catalog-work-background", "#{@kind}-intro", "movie-theme--#{@theme}"]
    template = TEMPLATES[@style&.template]
    palette = @style&.palette
    return classes unless template && PALETTES.include?(palette)

    classes + ["movie-scene--#{template}", "movie-palette--#{palette}"]
  end
end
