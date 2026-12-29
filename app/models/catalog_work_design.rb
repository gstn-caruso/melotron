require "securerandom"

class CatalogWorkDesign < ApplicationRecord
  STATES = %w[idle pending running completed failed disabled].freeze
  MAX_PILOT = 3

  validates :source_key, :reference, :locale, :identity_digest, :input_signature, presence: true
  validates :reference, format: { with: CatalogWorkDesignInput::REFERENCE }
  validates :locale, inclusion: { in: CatalogWorkDesignInput::LOCALES }
  validates :generation_state, inclusion: { in: STATES }

  def self.pilot
    references = ENV.fetch("MELOTRON_WORK_DESIGN_PILOT", "").split(",").map(&:strip).reject(&:empty?).uniq
    return [] if references.size > MAX_PILOT || references.any? { |ref| !CatalogWorkDesignInput::REFERENCE.match?(ref) }
    references
  end

  def self.request(entry, locale:, model: CatalogWorkDesignModel.new, pilot: self.pilot, retry_failed: false)
    input = CatalogWorkDesignInput.new(entry, locale: locale)
    return unless model.enabled? && pilot.size <= MAX_PILOT && pilot.include?(input.reference) && input.supported?

    design = create_or_find_by!(source_key: entry.source_key, reference: input.reference, locale: input.locale) do |record|
      record.identity_digest = input.identity_digest
      record.input_signature = input.signature
    end
    token = design.with_lock do
      current = CatalogWorkDesignInput.resolve(design.source_key, design.reference)
      next unless current
      input = CatalogWorkDesignInput.new(current, locale: locale)
      signature = input.signature
      next if %w[pending running].include?(design.generation_state)
      next if design.input_signature == signature && design.generation_state == "completed"
      # No automatic retry after failure on the same input. Explicitly changed
      # metadata is a new bounded request; idle is the initial record.
      next if !retry_failed && design.input_signature == signature && design.generation_state == "failed"
      request = SecureRandom.hex(16)
      design.update!(identity_digest: input.identity_digest, input_signature: signature, request_token: request,
        generation_state: "pending", generation_error: nil, requested_at: Time.current, started_at: nil)
      request
    end
    ActiveRecord.after_all_transactions_commit { GenerateCatalogWorkDesignJob.perform_later(design.id, token) } if token
    token
  end

  def self.published_for(entry, locale:)
    input = CatalogWorkDesignInput.new(entry, locale: locale)
    return unless input.reference && CatalogWorkDesignInput::LOCALES.include?(input.locale)
    design = find_by(source_key: entry.source_key, reference: input.reference, locale: input.locale)
    design if design&.published_signature.present? && input.supported? && design.publication_valid?(input)
  end

  def publication_valid?(input)
    source_key == input.entry.source_key && reference == input.reference && locale == input.locale &&
      published_model == CatalogWorkDesignModel::MODEL && published_signature.present? &&
      published_identity_digest == input.identity_digest && CatalogWorkDesignInput.normalize(published_payload).present?
  end

  def cover_path_for(entry, store: CatalogWorkDesignArtifact.new)
    input = CatalogWorkDesignInput.new(entry, locale: locale)
    return unless input.supported? && publication_valid?(input)
    return if entry.is_a?(CatalogSaga) ? entry.manual_cover_reference.present? : entry.manual_metadata.key?("artwork")
    store.path(artifact_digest)
  end

  def current_input
    entry = CatalogWorkDesignInput.resolve(source_key, reference)
    CatalogWorkDesignInput.new(entry, locale: locale) if entry
  end

  def claim(token)
    with_lock do
      next unless token.present? && request_token == token && generation_state == "pending"
      update!(generation_state: "running", started_at: Time.current)
      true
    end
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
end
