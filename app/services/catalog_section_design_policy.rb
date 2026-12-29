require Rails.root.join("lib/melotron_codex_saga/section_protocol")

# Opt-in only. The initial pilot may enable at most two independent surfaces;
# future widening is an explicit release/operational decision, not a scan.
class CatalogSectionDesignPolicy
  MAX_PILOT_SURFACES = MelotronCodexSaga::SectionProtocol::MAX_PILOT_SURFACES

  def self.enabled_surfaces
    return [] unless ENV["MELOTRON_SECTION_DESIGN_ENABLED"] == "1" && CatalogSectionDesignModel.new.enabled?

    surfaces = ENV.fetch("MELOTRON_SECTION_DESIGN_SURFACES", "").split(",").map(&:strip).reject(&:blank?).uniq
    MelotronCodexSaga::SectionProtocol.pilot_surfaces(surfaces)
  end

  def self.locale
    requested = ENV.fetch("MELOTRON_SECTION_DESIGN_LOCALE", I18n.default_locale.to_s)
    requested.presence_in(MelotronCodexSaga::SectionProtocol::LOCALES & I18n.available_locales.map(&:to_s))
  end

  def self.affected_surfaces(works)
    return [] if works.empty?

    surfaces = ["home"]
    works.each do |kind, category|
      surfaces << "movies" if kind == "movie"
      surfaces << "series" if kind == "series"
      surfaces << "music" if kind == "album"
      case MediaText.normalize(category)
      when "anime", "animes" then surfaces << "anime"
      when "documental", "documentales" then surfaces << "documentaries"
      when "recitales" then surfaces << "concerts"
      end
    end
    surfaces.uniq & enabled_surfaces
  end
end
