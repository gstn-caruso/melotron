require Rails.root.join("lib/melotron_codex_saga/work_protocol")

# Presentation tokens, never agent-supplied CSS or resource paths.
class CatalogBackgroundStyle < Data.define(:template, :palette)
  TEMPLATES = MelotronCodexSaga::WorkProtocol::BACKGROUND_TEMPLATES

  def self.from_payload(payload, poster:)
    return unless poster.is_a?(Hash)
    background = payload.is_a?(Hash) && payload["background"]
    return unless background.is_a?(Hash) && background.keys.sort == %w[palette poster_digest poster_identity template] &&
      TEMPLATES.include?(background["template"]) && background["poster_digest"] == poster["digest"] && background["poster_identity"] == poster["identity"] &&
      MelotronCodexSaga::WorkProtocol::COVER_CHOICES.fetch("palette").include?(poster["palette"]) &&
      background["palette"] == poster["palette"]

    new(background.fetch("template"), background.fetch("palette"))
  end
end
