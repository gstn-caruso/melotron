require Rails.root.join("lib/melotron_codex_saga/work_protocol")

# Presentation tokens, never agent-supplied CSS or resource paths.
class CatalogBackgroundStyle < Data.define(:template, :palette)
  TEMPLATES = MelotronCodexSaga::WorkProtocol::BACKGROUND_TEMPLATES

  # A scene is an affirmative setting claim, not a best-effort genre or
  # title guess. Original catalogue synopsis and explicit manual text are
  # evidence; a previous agent summary is not evidence for a new scene.
  def self.templates_for(entry)
    works = if entry.is_a?(CatalogSaga)
      return TEMPLATES if feudal_setting?(entry.manual_summary)
      entry.independent_works
    else
      [entry]
    end
    contextual = works.any? && works.all? do |work|
      text = work.manual_metadata.fetch("synopsis") { I18n.with_locale(:es) { work.original_synopsis&.fetch("text", nil) } }
      feudal_setting?(text)
    end
    contextual ? TEMPLATES : ["neutral"]
  end

  # Only an explicit positive setting at a sentence boundary. Conservative
  # fallback for ambiguous mentions, comparisons, negations or absent data.
  def self.feudal_setting?(text)
    text.to_s.match?(/(?:\A|[.!]\s+)(?:(?:the (?:film|story|series) is )?set in feudal Japan|(?:la (?:película|historia|serie) (?:está )?)?ambientad[ao] en (?:el )?Japón feudal)(?:[.,;:]|\z)/i)
  end
  private_class_method :feudal_setting?

  def self.from_payload(payload, poster:, templates: TEMPLATES)
    return unless poster.is_a?(Hash)
    background = payload.is_a?(Hash) && payload["background"]
    return unless background.is_a?(Hash) && background.keys.sort == %w[palette poster_digest poster_identity template] &&
      TEMPLATES.include?(background["template"]) && background["poster_digest"] == poster["digest"] && background["poster_identity"] == poster["identity"] &&
      MelotronCodexSaga::WorkProtocol::COVER_CHOICES.fetch("palette").include?(poster["palette"]) &&
      background["palette"] == poster["palette"]

    template = background.fetch("template")
    new(templates.include?(template) ? template : "neutral", background.fetch("palette"))
  end
end
