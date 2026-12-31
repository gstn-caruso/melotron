require "uri"

class CatalogNavigation
  FOLDER_TABS = { "peliculas" => "movies", "series" => "series", "musica" => "music", "recitales" => "concerts" }.freeze
  FolderLink = Data.define(:section, :name, :tab, :folder)

  attr_reader :active_section

  def initialize(folders:, folder: nil, tab: nil, search: false, browsing: false, home_category: nil, saga_navigation: nil)
    @folders = folders
    @active_section = if tab.in?(%w[live-tv stremio])
      tab
    elsif saga_navigation && folder.present? && tab.in?(%w[movies series])
      link_for_folder(folder, tab: tab)&.section || section_for_saga(saga_navigation)
    elsif saga_navigation
      section_for_saga(saga_navigation)
    elsif home_category
      section_for_category(home_category)
    elsif search
      "search"
    else
      link = folder.present? ? link_for_folder(folder, tab: tab) : link_for_tab(tab)
      if link
        link.section
      elsif folder || tab == "browse" || browsing
        "browse"
      end
    end
  end

  def folder_links
    @folder_links ||= begin
      links = @folders.reject { |name| CatalogClassification.anime_folder?(name) }.map do |name|
        FolderLink.new(HomeCatalog.folder_key(name), name, folder_tab(name), name)
      end
      if @folders.any? { |name| CatalogClassification.anime_folder?(name) }
        { "movies" => "Películas", "series" => "Series" }.each do |tab, name|
          next if links.any? { |link| link.tab == tab }

          links << FolderLink.new(HomeCatalog.folder_key(name), I18n.t("ui.#{tab}"), tab, nil)
        end
      end
      links
    end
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
      when "/inicio", "/explorar"
        if uri.path == "/inicio" && !fields.key?("tipo") && !fields.key?("carpeta")
          key = fields["categoria"]
          return "home" if key.blank? || key == HomeCatalog::ALL_KEY
          folder = @folders.find { |name| HomeCatalog.folder_key(name) == key }
          return link_for_folder(folder, tab: primary_tab(navigation))&.section if related_folder?(folder, navigation)
          return navigation.origin_section if valid_editorial_section?(navigation)
          return "home"
        end

        folder = fields["carpeta"]
        tab = fields["tipo"].presence_in(%w[movies series]) || primary_tab(navigation)
        return link_for_folder(folder, tab: tab)&.section if related_folder?(folder, navigation)
        if (folder.blank? || CatalogClassification.canonical_cinema_folder?(tab, folder)) && fields["tipo"].in?(%w[movies series]) && related_tab?(tab, navigation)
          return link_for_tab(tab)&.section
        end
      when %r{\A/peliculas/#{MovieSlug::SEGMENT}\z}
        slug = uri.path.delete_prefix("/peliculas/")
        member = navigation.visible_members.find do |work|
          work.entry.is_a?(MediaItem) && work.entry.kind == "movie" && work.entry.movie_slug == slug
        end
        section = section_for_entry(member&.entry)
        return section if section
      when %r{\A/series/#{SeriesSlug::SEGMENT}\z}
        slug = uri.path.delete_prefix("/series/")
        member = navigation.visible_members.find do |work|
          work.entry.is_a?(CatalogGroup) && work.entry.kind == "series" && work.entry.series_slug == slug
        end
        section = section_for_entry(member&.entry)
        return section if section
      when %r{\A/(titulo|coleccion)/([1-9]\d*)\z}
        kind, id = uri.path.split("/").last(2)
        member = navigation.visible_members.find do |work|
          (kind == "titulo" ? work.media_item_id : work.media_collection_id).to_s == id
        end
        section = section_for_entry(member&.entry)
        return section if section
      end
    end

    canonical_saga_section(navigation)
  end

  def valid_editorial_section?(navigation)
    return true if navigation.origin_section == "home"

    link = folder_links.find { |entry| entry.section == navigation.origin_section }
    link && (related_folder?(link.folder, navigation) || related_tab?(link.tab, navigation))
  end

  def related_folder?(folder, navigation)
    @folders.include?(folder) && navigation.visible_members.any? { |member| member.entry.category == folder }
  end

  def related_tab?(tab, navigation)
    tab.in?(%w[movies series]) && navigation.visible_members.any? { |member| CatalogClassification.tab_for(member.entry.kind) == tab }
  end

  def canonical_saga_section(navigation)
    root = navigation.saga.root_path.split("/").first
    return link_for_folder(root, tab: primary_tab(navigation))&.section || "home" if related_folder?(root, navigation)

    members = navigation.visible_members.sort_by { |member| [%w[series movie].index(member.role) || 2, member.id] }
    members.filter_map { |member| section_for_entry(member.entry) }.first || "home"
  end

  def section_for_category(category)
    return "home" if category.key == HomeCatalog::ALL_KEY

    folders = category.entries.map(&:category).uniq
    tabs = category.entries.map { |entry| CatalogClassification.tab_for(entry.kind) }.uniq
    if folders.one? && !CatalogClassification.anime_folder?(folders.first)
      section = link_for_folder(folders.first)&.section
      return section if section
    end

    tabs.one? ? (link_for_tab(tabs.first)&.section || "home") : "home"
  end

  def primary_tab(navigation)
    navigation.visible_members.any? { |member| member.role == "series" } ? "series" : "movies"
  end

  def section_for_entry(entry)
    return unless entry

    link_for_folder(entry.category, tab: CatalogClassification.tab_for(entry.kind))&.section
  end

  def link_for_tab(tab)
    folder_links.find { |link| tab && link.tab == tab }
  end

  def link_for_folder(folder, tab: nil)
    return link_for_tab(tab.presence_in(%w[movies series]) || "series") if CatalogClassification.anime_folder?(folder)

    folder_links.find { |link| folder && link.folder == folder }
  end

  def folder_tab(name)
    FOLDER_TABS[MediaText.normalize(name)]
  end
end
