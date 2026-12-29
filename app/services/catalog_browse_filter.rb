class CatalogBrowseFilter
  TABS = {
    "movies" => "ui.movies", "series" => "ui.series", "music" => "ui.music",
    "concerts" => "ui.concerts", "videos" => "ui.videos"
  }.freeze
  MUSIC_VIEWS = %w[artist year recent].freeze

  attr_reader :tab, :query, :folder, :category, :advanced

  def initialize(tab:, query:, folder:, category:, order:, view:, folders:, advanced: {})
    @tab = tab.presence_in(TABS.keys)
    @query = query.to_s.strip.first(120)
    @folder = folder.presence_in(folders)
    @category = category.presence
    @order = order
    @view = view
    @advanced = advanced
    @valid = folder.blank? || @folder.present?
  end

  def valid?
    @valid
  end

  def searching?
    query.present?
  end

  def music?
    tab == "music" && !searching?
  end

  def concerts?
    tab == "concerts" && !searching?
  end

  def saga_surface?
    !searching? && !music? && !concerts? && MediaText.normalize(folder) != "recitales" &&
      (cinema? || tab == "videos" || folder.present?)
  end

  def cinema?
    tab.in?(%w[movies series]) && !searching?
  end

  # Style is independent of which catalog query, sorting or shelf policy applies.
  def cinema_surface?
    !searching? && !music? && (cinema? || folder.present? || tab.in?(%w[concerts videos]))
  end

  def cinema_landing?
    cinema? && category.blank? && sort.nil? && advanced.values.all?(&:blank?) && @view != "all"
  end

  def catalog_landing?
    cinema_surface? && !concerts? && category.blank? && sort.nil? && advanced.values.all?(&:blank?) && @view != "all"
  end

  def title
    searching? ? I18n.t("catalog.search") : folder || I18n.t(TABS.fetch(tab, "catalog.search"))
  end

  def sort_orders
    return if music?

    orders = CatalogScores::ORDERS if searching? || !tab.in?(%w[music videos])
    tab.in?(%w[movies series]) || folder.present? || tab == "videos" ? ["year", *orders] : orders
  end

  def sort
    @order if sort_orders&.include?(@order)
  end

  def catalog_view
    music_view || ("all" if @view == "all" && !searching?)
  end

  def music_views
    MUSIC_VIEWS if music?
  end

  def music_view
    (@view.presence_in(MUSIC_VIEWS) || MUSIC_VIEWS.first) if music?
  end

  def concert_category
    category || folder
  end

  def concert_view
    @view.presence_in(ConcertCatalog::VIEWS) || ConcertCatalog::VIEWS.first
  end
end
