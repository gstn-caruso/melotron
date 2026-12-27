module FavoritesHelper
  BUTTON_STYLES = {
    standard: "button button-secondary",
    compact: "icon-button",
    album: "album-play album-enqueue button button-secondary",
    track: "album-control",
    video: "video-icon"
  }.freeze

  def favorite_form_key(entry)
    "#{current_profile.id}-#{entry_favorite_path(entry).parameterize}"
  end

  def favorite_section_id(tab, folder)
    "browse-favorites-#{current_profile.id}-#{tab}-#{Digest::SHA256.hexdigest(folder.to_s).first(12)}"
  end

  def favorite_form_target(entry, style)
    "[data-favorite-key='#{favorite_form_key(entry)}'][data-favorite-style='#{style}']"
  end
end
