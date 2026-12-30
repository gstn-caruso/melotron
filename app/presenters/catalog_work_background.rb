# A bounded presentation component: a cached design can select only known
# artwork and palette classes. Undesigned works retain their catalogue theme.
class CatalogWorkBackground
  TEMPLATES = { "neutral" => "neutral", "feudal_japan" => "feudal-japan" }.freeze
  PALETTES = %w[dusk ocean forest amber mono burgundy].freeze

  def initialize(theme:, style: nil, kind: :movie)
    @theme = theme
    @kind = %i[saga series extra].include?(kind) ? kind.to_s : "movie"
    @style = style
  end

  def classes
    classes = ["catalog-work-background", "#{@kind}-intro", "movie-theme--#{@theme}"]
    template = TEMPLATES[@style&.template]
    palette = @style&.palette
    return classes unless template && PALETTES.include?(palette)

    classes + ["movie-scene--#{template}", "movie-palette--#{palette}"]
  end
end
