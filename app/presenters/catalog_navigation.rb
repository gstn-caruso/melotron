class CatalogNavigation
  FOLDER_TABS = { "peliculas" => "movies", "series" => "series", "musica" => "music", "recitales" => "concerts" }.freeze
  FolderLink = Data.define(:section, :name, :tab)

  attr_reader :active_section

  def initialize(folders:, folder: nil, tab: nil, search: false, browsing: false, home_category: nil)
    @folders = folders
    @active_section = if home_category
      section_for_category(home_category)
    elsif search
      "search"
    else
      folder ||= folders.find { |name| folder_tab(name) == tab } if tab.in?(FOLDER_TABS.values)
      if folders.include?(folder)
        HomeCatalog.folder_key(folder)
      elsif folder || tab == "browse" || browsing
        "browse"
      end
    end
  end

  def folder_links
    @folders.map { |name| FolderLink.new(HomeCatalog.folder_key(name), name, folder_tab(name)) }
  end

  def active_folder_named?(title)
    folder_links.any? { |link| link.section == active_section && MediaText.normalize(link.name) == MediaText.normalize(title) }
  end

  private

  def section_for_category(category)
    return "home" if category.key == HomeCatalog::ALL_KEY

    folders = category.entries.map(&:category).uniq
    return HomeCatalog.folder_key(folders.first) if folders.one? && @folders.include?(folders.first)

    tabs = category.entries.map { |entry| tab_for_kind(entry.kind) }.uniq
    if tabs.one? && (folder = @folders.find { |name| tabs.first && folder_tab(name) == tabs.first })
      HomeCatalog.folder_key(folder)
    else
      "home"
    end
  end

  def tab_for_kind(kind)
    case kind
    when "movie" then "movies"
    when "series", "episode" then "series"
    when "album", "track" then "music"
    end
  end

  def folder_tab(name)
    FOLDER_TABS[MediaText.normalize(name)]
  end
end
