require "test_helper"

class ArtistCreditTest < ActiveSupport::TestCase
  test "normalizes whitespace, Unicode composition and case folding while preserving display names" do
    assert_equal "Árbol / Straße", ArtistCredit.new("  Árbol  /  Straße ").display_name
    assert_equal ArtistCredit.new("A\u0301RBOL  /  STRASSE").key, ArtistCredit.new("Árbol / Straße").key
    assert_not_equal ArtistCredit.new("Árbol / Straße").key, ArtistCredit.new("Arbol / Straße").key
    assert_not_equal ArtistCredit.new("Árbol / Straße").key, ArtistCredit.new("Árbol").key
    assert_nil ArtistCredit.new(nil).key
    assert_nil ArtistCredit.new("  ").key
  end
end
