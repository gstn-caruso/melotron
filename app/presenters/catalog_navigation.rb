require "uri"

class CatalogNavigation
  FOLDER_TABS = { "peliculas" => "movies", "series" => "series", "musica" => "music", "recitales" => "concerts" }.freeze
  FolderLink = Data.define(:section, :name, :tab)

  attr_reader :active_section

  def initialize(folders:, folder: nil, tab: nil, search: false, browsing: false, home_category: nil, saga_navigation: nil)
    @folders = folders
    @active_section = if saga_navigation
      section_for_saga(saga_navigation)
    elsif home_category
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

  # A saga is not a navigation category of its own. Recover the known
  # catalogue origin, or choose a deterministic category from its visible works.
  def section_for_saga(navigation)
    if navigation.origin
      uri = URI.parse(navigation.origin)
      fields = URI.decode_www_form(uri.query.to_s).to_h
      case uri.path
      when "/inicio"
        key = fields["categoria"]
        return "home" if key.blank? || key == HomeCatalog::ALL_KEY
        folder = @folders.find { |name| HomeCatalog.folder_key(name) == key }
        return HomeCatalog.folder_key(folder) if related_folder?(folder, navigation)
        return navigation.origin_section if valid_editorial_section?(navigation)
        return "home"
      when "/explorar"
        folder = fields["carpeta"]
        return HomeCatalog.folder_key(folder) if related_folder?(folder, navigation)
        if folder.blank?
          tab = fields["tipo"]
          candidate = @folders.find { |name| folder_tab(name) == tab } if tab.in?(%w[movies series])
          return HomeCatalog.folder_key(candidate) if candidate && related_tab?(tab, navigation)
        end
      when %r{\A/peliculas/#{MovieSlug::SEGMENT}\z}
        slug = uri.path.delete_prefix("/peliculas/")
        member = navigation.visible_members.find do |work|
          work.entry.is_a?(MediaItem) && work.entry.kind == "movie" && work.entry.movie_slug == slug
        end
        folder = member&.entry&.category
        return HomeCatalog.folder_key(folder) if @folders.include?(folder)
      when %r{\A/(titulo|coleccion)/([1-9]\d*)\z}
        kind, id = uri.path.split("/").last(2)
        member = navigation.visible_members.find do |work|
          (kind == "titulo" ? work.media_item_id : work.media_collection_id).to_s == id
        end
        folder = member&.entry&.category
        return HomeCatalog.folder_key(folder) if @folders.include?(folder)
      end
    end

    canonical_saga_section(navigation)
  end

  def valid_editorial_section?(navigation)
    return true if navigation.origin_section == "home"

    folder = @folders.find { |name| HomeCatalog.folder_key(name) == navigation.origin_section }
    folder && (related_folder?(folder, navigation) || related_tab?(folder_tab(folder), navigation))
  end

  def related_folder?(folder, navigation)
    @folders.include?(folder) && navigation.visible_members.any? { |member| member.entry.category == folder }
  end

  def related_tab?(tab, navigation)
    tab.in?(%w[movies series]) && navigation.visible_members.any? { |member| tab_for_kind(member.entry.kind) == tab }
  end

  def canonical_saga_section(navigation)
    root = navigation.saga.root_path.split("/").first
    return HomeCatalog.folder_key(root) if related_folder?(root, navigation)

    members = navigation.visible_members.sort_by { |member| [%w[series movie].index(member.role) || 2, member.id] }
    folder = members.filter_map { |member| member.entry.category.presence_in(@folders) }.first
    folder ? HomeCatalog.folder_key(folder) : "home"
  end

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
