require "test_helper"

class CatalogNavigationTest < ActiveSupport::TestCase
  FOLDERS = ["Documentales", "Películas", "Música"].freeze

  test "search prevails over folder or tab" do
    assert_equal "search", navigation(folder: "Documentales", tab: "movies", search: true).active_section
  end

  test "explicit folder and recognized tab have stable navigation links" do
    assert_equal HomeCatalog.folder_key("Documentales"), navigation(folder: "Documentales").active_section
    assert_equal HomeCatalog.folder_key("Música"), navigation(tab: "music").active_section
    assert_equal [nil, "movies", "music"], navigation.folder_links.map(&:tab)
  end

  test "unknown folder and generic browse use browse section; landing has none" do
    assert_equal "browse", navigation(folder: "Unknown").active_section
    assert_equal "browse", navigation(browsing: true).active_section
    assert_nil navigation.active_section
  end

  private

  def navigation(**context)
    CatalogNavigation.new(folders: FOLDERS, **context)
  end
end
