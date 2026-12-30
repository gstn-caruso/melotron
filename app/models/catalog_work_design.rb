require "securerandom"

class CatalogWorkDesign < ApplicationRecord
  STATES = %w[idle pending running completed failed disabled].freeze
  MAX_PILOT = 3
  RETIRE_AFTER = 15.minutes

  validates :source_key, :reference, :locale, :identity_digest, :input_signature, presence: true
  validates :reference, format: { with: CatalogWorkDesignInput::REFERENCE }
  validates :locale, inclusion: { in: CatalogWorkDesignInput::LOCALES }
  validates :generation_state, inclusion: { in: STATES }

  def self.pilot
    references = ENV.fetch("MELOTRON_WORK_DESIGN_PILOT", "").split(",").map(&:strip).reject(&:empty?)
    return [] if references.size > MAX_PILOT || references.uniq.size != references.size || references.any? { |ref| !CatalogWorkDesignInput::REFERENCE.match?(ref) }
    references
  end

  def self.request(entry, locale:, model: CatalogWorkDesignModel.new, pilot: self.pilot, retry_failed: false, poster_snapshot: nil)
    input = CatalogWorkDesignInput.new(entry, locale: locale, poster_snapshot: poster_snapshot)
    return if poster_snapshot && !input.poster_snapshot
    return unless model.enabled? && pilot.size <= MAX_PILOT && pilot.include?(input.reference) && input.supported?

    design = create_or_find_by!(source_key: entry.source_key, reference: input.reference, locale: input.locale) do |record|
      record.identity_digest = input.identity_digest
      record.input_signature = input.signature
    end
    token = design.with_lock do
      current = CatalogWorkDesignInput.resolve(design.source_key, design.reference)
      next unless current
      selected_poster = poster_snapshot
      input = CatalogWorkDesignInput.new(current, locale: locale, poster_snapshot: selected_poster)
      next if poster_snapshot && !input.poster_snapshot
      signature = input.signature
      if poster_snapshot && design.input_signature == signature && design.poster_snapshot != input.poster_snapshot
        design.update!(poster_snapshot: input.poster_snapshot)
      end
      # A new poster revision may supersede a stale token; identical inputs
      # never fan out. The generation job serializes distinct work requests.
      next if %w[pending running].include?(design.generation_state) &&
        (!poster_snapshot || design.input_signature == signature)
      next if design.input_signature == signature && design.generation_state == "completed"
      # No automatic retry after failure on the same input. Explicitly changed
      # metadata is a new bounded request; idle is the initial record.
      next if !retry_failed && design.input_signature == signature && design.generation_state == "failed"
      request = SecureRandom.hex(16)
      attributes = { identity_digest: input.identity_digest, input_signature: signature, request_token: request,
        generation_state: "pending", generation_error: nil, requested_at: Time.current, started_at: nil }
      attributes[:poster_snapshot] = input.poster_snapshot if poster_snapshot
      design.update!(attributes)
      request
    end
    ActiveRecord.after_all_transactions_commit { design.enqueue_generation(token) } if token
    token
  end

  def self.published_for(entry, locale:)
    input = CatalogWorkDesignInput.new(entry, locale: locale)
    return unless input.reference && CatalogWorkDesignInput::LOCALES.include?(input.locale)
    design = find_by(source_key: entry.source_key, reference: input.reference, locale: input.locale)
    design if design&.published_signature.present? && input.supported? && design.publication_valid?(input)
  end

  # The background has no localized text. Its canonical plan is shared across
  # profiles and languages, while existing cover publication remains separate.
  def self.background_style_for(entry, poster_entry: entry)
    design = published_for(entry, locale: :es)
    return unless design

    input = CatalogWorkDesignInput.new(entry, locale: :es, poster_snapshot: design.poster_snapshot)
    poster = input.poster_snapshot
    return unless poster && poster["reference"] == CatalogWorkDesignInput.reference(poster_entry)

    CatalogBackgroundStyle.from_payload(design.published_payload, poster: poster, templates: CatalogBackgroundStyle.templates_for(entry))
  end

  def publication_valid?(input)
    source_key == input.entry.source_key && reference == input.reference && locale == input.locale &&
      published_model == CatalogWorkDesignModel::MODEL && published_signature.present? &&
      published_identity_digest == input.identity_digest && CatalogWorkDesignInput.normalize(published_payload, published: true).present?
  end

  def cover_path_for(entry, store: CatalogWorkDesignArtifact.new)
    input = CatalogWorkDesignInput.new(entry, locale: locale)
    return unless input.supported? && publication_valid?(input)
    return if entry.is_a?(CatalogSaga) ? entry.manual_cover_reference.present? : entry.manual_metadata.key?("artwork")
    store.path(artifact_digest, kind: input.kind)
  end

  def current_input
    entry = CatalogWorkDesignInput.resolve(source_key, reference)
    return unless entry
    enhanced = CatalogWorkDesignInput.new(entry, locale: locale, poster_snapshot: poster_snapshot)
    return enhanced if enhanced.poster_snapshot && enhanced.signature == input_signature
    CatalogWorkDesignInput.new(entry, locale: locale)
  end

  def enqueue_generation(token, job: GenerateCatalogWorkDesignJob)
    return false unless with_lock { request_token == token && token.present? && generation_state == "pending" }

    result = job.perform_later(id, token)
    return true if result && (!result.respond_to?(:successfully_enqueued?) || result.successfully_enqueued?)

    mark_enqueue_failure(token)
  rescue StandardError => error
    Rails.logger.warn("Catalog work design #{id}: enqueue #{error.class}")
    mark_enqueue_failure(token)
  end

  # Only an operator who has independently verified the worker/bridge turn is
  # no longer running may retire an expired exact request. Never enqueues;
  # a retry remains a separate deliberate action with a new token.
  def retire_stale_request(token, verified_stopped: false, now: Time.current)
    return false unless verified_stopped && token.present?

    with_lock do
      since = started_at || requested_at
      next false unless request_token == token && %w[pending running].include?(generation_state) && since && since <= now - RETIRE_AFTER

      update!(generation_state: "failed", generation_error: "retired", request_token: nil)
      true
    end
  end

  def claim(token)
    with_lock do
      next unless token.present? && request_token == token && generation_state == "pending"
      update!(generation_state: "running", started_at: Time.current)
      true
    end
  end

  # A changed or missing cache image invalidates only the evidence that
  # belonged to this exact in-flight request. The published cover/payload
  # stay intact, and a newer token keeps its own snapshot.
  def invalidate_poster_snapshot(token, expected_snapshot)
    with_lock do
      if request_token == token && generation_state == "running" && poster_snapshot == expected_snapshot
        update!(poster_snapshot: nil, generation_state: "failed", generation_error: "stale")
      end
    end
    false
  end

  def finish(token, attributes)
    with_lock do
      next false unless request_token == token && generation_state == "running"
      input = current_input
      if !input || input.signature != input_signature
        update!(generation_state: "failed", generation_error: "stale")
        next false
      end
      update!(attributes)
      generation_state == "completed"
    end
  end
  private

  def mark_enqueue_failure(token)
    with_lock do
      if request_token == token && generation_state == "pending"
        update!(generation_state: "failed", generation_error: "enqueue")
      end
    end
    false
  end

end
