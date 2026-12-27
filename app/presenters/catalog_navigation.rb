class CatalogNavigation
  FOLDER_TABS = { "peliculas" => "movies", "series" => "series", "musica" => "music", "recitales" => "concerts" }.freeze
  FolderLink = Data.define(:section, :name, :tab)

  attr_reader :active_section

  def initialize(folders:, folder: nil, tab: nil, search: false, browsing: false)
    @folders = folders
    @active_section = if search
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

  private

  def folder_tab(name)
    FOLDER_TABS[MediaText.normalize(name)]
  end
end
