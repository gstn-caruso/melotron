require "test_helper"

class CatalogGenreGroupsTest < ActiveSupport::TestCase
  test "screen exploration recognizes aliases and multiple genres" do
    groups = CatalogGenreGroups.new(music: false)
    assert_equal [:action_adventure, :drama, :suspense], groups.keys(["Acción / Drama; noir"])
    assert_equal [:other], groups.keys(["Unclassified"])
    assert_empty groups.keys([" "])
  end

  test "music exploration prioritizes genre groups and maps alternative to rock" do
    groups = CatalogGenreGroups.new(music: true)
    assert_equal [:jazz_blues, :rock], groups.keys(["Jazz Rock; Indie"])
    assert_equal [:other], groups.keys(["Unclassified"])
  end

  test "editorial grouping is stricter than exploration" do
    catalog = HomeCatalog.new(items: MediaItem.none, collections: MediaCollection.none)
    assert_equal [:action_adventure, :drama], catalog.send(:genre_keys, ["Acción / Drama; noir"])
    assert_empty catalog.send(:genre_keys, ["Unclassified"])
  end
end
