require "digest"
require "securerandom"

# A short editorial description of a series from its own recorded synopsis.
# The original description and manual overrides have distinct provenance.
class SeriesSynopsis
  MODEL = "gpt-6-luna"
  SUMMARY_LIMIT = 400
  SOURCE_LIMIT = 1200

  attr_reader :series

  def initialize(series)
    @series = series
  end

  def supported?
    @series.kind == "series" && @series.available? &&
      !@series.manual_metadata.key?("synopsis") && source_text.present?
  end

  def reference = "collection:#{@series.id}"

  def identity
    digest([@series.source_key, reference, @series.catalog_identity, @series.display_title, @series.display_year, @series.catalog_imdb_id])
  end

  def inventory
    return unless supported?

    { "ref" => reference, "title" => @series.display_title.to_s.first(120),
      "year" => @series.display_year, "synopsis" => source_text }.compact
  end

  def signature
    digest([identity, inventory, "series-synopsis-v1"])
  end

  def self.normalize(text)
    return unless text.is_a?(String) && text.valid_encoding? && text.strip.present? &&
      text.length <= SUMMARY_LIMIT && !text.match?(/[<>\p{Cc}]/)

    text.strip
  end

  # Standalone work is optional and uses the same provenance document, not a
  # new history/table. An identical failed signature is never retried.
  def request
    return unless CatalogDescriptionsPolicy.standalone_allowed?(@series) && CatalogSagaEditorial.model.enabled?

    token = @series.with_current_catalog_lock do
      next unless supported? && CatalogDescriptionsPolicy.standalone_allowed?(@series)
      document = @series.editorial_overview || {}
      current = document["request"] || {}
      next if document["signature"] == signature && document["identity"] == identity
      next if current["signature"] == signature && %w[pending running failed].include?(current["state"])

      token = SecureRandom.hex(16)
      @series.update!(editorial_overview: document.merge("request" => { "token" => token,
        "signature" => signature, "state" => "pending" }))
      token
    end
    if token
      ActiveRecord.after_all_transactions_commit do
        begin
          result = GenerateSeriesSynopsisJob.perform_later(@series.id, token)
          fail_request(token, "enqueue") unless result && (!result.respond_to?(:successfully_enqueued?) || result.successfully_enqueued?)
        rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError, ActiveRecord::ActiveRecordError
          fail_request(token, "enqueue")
        end
      end
    end
    token
  end

  def claim(token)
    @series.with_current_catalog_lock do
      document = @series.editorial_overview || {}
      current = document["request"] || {}
      next unless token.present? && current["token"] == token && current["state"] == "pending"
      if !supported? || current["signature"] != signature
        @series.update!(editorial_overview: document.merge("request" => current.merge("state" => "failed", "error" => "stale")))
        next
      end
      @series.update!(editorial_overview: document.merge("request" => current.merge("state" => "running")))
      current["signature"]
    end
  end

  def finish_request(token, text, expected_signature:)
    @series.with_current_catalog_lock do
      document = @series.editorial_overview || {}
      current = document["request"] || {}
      next false unless token.present? && current["token"] == token && current["state"] == "running"
      attributes = publication_attributes(text, expected_signature: expected_signature)
      unless attributes && CatalogDescriptionsPolicy.standalone_allowed?(@series)
        @series.update!(editorial_overview: document.merge("request" => current.merge("state" => "failed", "error" => "stale")))
        next false
      end
      @series.update!(attributes)
      PrepareBriefSynopsisJob.notify(@series)
      true
    end
  end

  def fail_request(token, reason)
    @series.with_current_catalog_lock do
      document = @series.editorial_overview || {}
      current = document["request"] || {}
      next false unless token.present? && current["token"] == token && %w[pending running].include?(current["state"])
      # An enqueue failure cannot revoke a job that already claimed the token.
      next false if reason == "enqueue" && current["state"] == "running"
      @series.update!(editorial_overview: document.merge("request" => current.merge("state" => "failed", "error" => reason)))
      false
    end
  end

  # Caller must already have a response from a scoped Luna request. Recheck
  # the exact evidence under lock before saving, not at request/render time.
  def publish(text, expected_signature:)
    @series.with_current_catalog_lock do
      attributes = publication_attributes(text, expected_signature: expected_signature)
      next false unless attributes

      @series.update!(attributes)
      PrepareBriefSynopsisJob.notify(@series)
      true
    end
  end

  # The saga holds the collection lock before coordinating both publications.
  def publication_attributes(text, expected_signature:)
    summary = self.class.normalize(text)
    return unless summary && supported? && signature == expected_signature

    { editorial_overview: { "identity" => identity, "signature" => signature,
      "summary" => summary, "model" => MODEL, "source" => "local_series_synopsis", "generated_at" => Time.current.iso8601 } }
  end

  def published_description
    return unless supported?
    publication = @series.editorial_overview
    return unless publication.is_a?(Hash) && publication["identity"] == identity &&
      publication["source"] == "local_series_synopsis" && publication["model"] == MODEL &&
      publication["signature"].to_s.match?(/\A[0-9a-f]{64}\z/)
    summary = self.class.normalize(publication["summary"])
    { "text" => summary, "language" => "es", "editorial" => true } if summary
  end

  private

  def source_text
    text = @series.original_synopsis&.fetch("text", nil)
    cleaned = text.to_s.scrub.gsub(/[\p{Cc}]/, " ").squish.first(SOURCE_LIMIT)
    cleaned if cleaned.length >= 40
  end

  def digest(value) = Digest::SHA256.hexdigest(value.to_json)
end
