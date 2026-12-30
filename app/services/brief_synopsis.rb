require "digest"

# Editorial presentation is a separate local publication. Source and manual
# text are preserved. The job extracts complete leading sentences; it never
# generates a plot or asks a model on a page visit.
class BriefSynopsis
  LIMIT = 400
  SENTENCES = 3
  VERSION = 1
  LOCALES = %w[es en].freeze

  def self.enabled? = ENV["MELOTRON_BRIEF_SYNOPSIS_ENABLED"] == "1"

  def initialize(entry)
    @entry = entry
  end

  def self.extract(text)
    clean = text.to_s.scrub.squish
    return if clean.blank?
    # A complete source sentence, never a cut word or fabricated ending.
    sentences = clean.scan(/.+?[.!?…]+["”’»)]*(?=\s|\z)/)
    selected = []
    sentences.first(SENTENCES).each do |sentence|
      sentence = sentence.strip
      break if (selected + [sentence]).join(" ").length > LIMIT

      selected << sentence
    end
    return clean if clean.length <= LIMIT && sentences.size <= SENTENCES

    selected.join(" ").presence
  end

  def prepare
    @entry.with_current_catalog_lock do
      return false unless @entry.available?

      publications = LOCALES.filter_map do |locale|
        source = I18n.with_locale(locale) { @entry.display_synopsis }
        next unless source && source["text"].present?

        text = self.class.extract(source["text"])
        [locale, { "signature" => signature(source), "text" => text,
          "source" => source["editorial"] ? "editorial_source" : "source_sentences", "version" => VERSION }]
      end.to_h
      return false if @entry.brief_synopses == publications

      @entry.update!(brief_synopses: publications)
      true
    end
  end

  def needs_prepare?
    expected = LOCALES.filter_map do |locale|
      source = I18n.with_locale(locale) { @entry.display_synopsis }
      [locale, signature(source)] if source && source["text"].present?
    end.to_h
    current = @entry.brief_synopses.filter_map do |locale, value|
      [locale, value["signature"]] if value.is_a?(Hash) && value["version"] == VERSION
    end.to_h
    expected != current
  end

  def published_description(source)
    return unless source && source["text"].present?

    publication = @entry.brief_synopses[I18n.locale.to_s]
    if publication.is_a?(Hash) && publication["version"] == VERSION && publication["signature"] == signature(source) &&
        publication["text"].is_a?(String) && publication["text"].length.between?(1, LIMIT)
      return source.merge("text" => publication.fetch("text"))
    end
    # Existing short manual or original material is itself already a concise
    # synopsis. Long unprocessed sources wait for the job, not a GET rewrite.
    source if source["text"].length <= LIMIT
  end

  private

  def signature(source)
    Digest::SHA256.hexdigest([@entry.catalog_identity, source, VERSION].to_json)
  end
end
