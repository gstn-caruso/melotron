ArtistCredit = Data.define(:name) do
  def display_name
    name.to_s.squish.presence
  end

  def key
    display_name&.downcase(:fold)&.unicode_normalize
  end
end
