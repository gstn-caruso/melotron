require "digest"
require "securerandom"

class CatalogSaga < ApplicationRecord
  MAX_ENQUEUE_ATTEMPTS = 3
  DEBOUNCE = 30.seconds
  RECOVERY_INTERVAL = 15.minutes

  has_many :members, class_name: "CatalogSagaMember", dependent: :delete_all
  scope :in_source_key, ->(key) { where(source_key: key) }

  validates :source_key, :root_path, :title, presence: true
  validates :generation_state, inclusion: { in: %w[idle pending running completed failed disabled] }

  def display_title
    manual_title.presence || title
  end

  def display_summary
    manual_summary.nil? ? summary : manual_summary
  end

  def visible_members
    entries = members.loaded? ? members.to_a : members.includes(:media_item, :media_collection).to_a
    loaded = entries.select(&:visible?)
    order = editorial_order.each_with_index.to_h
    loaded.sort_by { |member| [order.fetch(member.reference, editorial_order.size), member.id] }
  end

  def independent_works(entries = visible_members)
    CatalogSagaWorks.from_members(entries).entries
  end

  def qualified?(entries = visible_members)
    CatalogSagaWorks.from_members(entries).qualified?
  end

  def cover_member(entries = visible_members)
    CatalogSagaCoverSelection.new(self, entries).cover_member
  end

  def representative_member(entries = visible_members)
    CatalogSagaCoverSelection.new(self, entries).representative_member
  end

  def poster_import_member(entries = visible_members)
    CatalogSagaCoverSelection.new(self, entries).poster_import_member
  end

  # New discovery requests are staged with the index transaction, then dispatched
  # only after commit. Re-indexing identical members cannot create another request.
  def request_generation!(force: false, enabled: CatalogSagaEditorial.model.enabled?)
    token = with_lock do
      next unless generation_eligible?

      input = CatalogDescriptionsPolicy.for_request(self)
      signature = input.signature
      # Enabling a contextual pilot cannot supersede an already pending v1
      # token merely because its new schema/evidence differs.
      if input.is_a?(CatalogSagaContextInput) && %w[pending running].include?(generation_state)
        next if input_signature == CatalogSagaEditorialInput.new(self).signature
      end
      # Disabling/removing a contextual pilot cannot spend a fresh legacy
      # call on the same membership, regardless of prior request outcome.
      if !force && input.is_a?(CatalogSagaEditorialInput)
        next if CatalogSagaContextInput.same_membership?(input_signature, signature)
      end
      next if !force && signature == input_signature

      request = SecureRandom.hex(16)
      update!(input_signature: signature, request_token: request,
        generation_state: enabled ? "pending" : "disabled", generation_error: nil,
        requested_at: Time.current, enqueued_at: nil, started_at: nil, enqueue_attempts: 0)
      request if enabled
    end
    ActiveRecord.after_all_transactions_commit { enqueue_generation(token) } if token
    token
  end

  def enqueue_generation(token)
    enqueue = with_lock do
      next unless generation_state == "pending" && request_token == token
      next unless generation_eligible?
      next if enqueued_at && enqueued_at > RECOVERY_INTERVAL.ago

      if enqueue_attempts >= MAX_ENQUEUE_ATTEMPTS
        update!(generation_state: "failed", generation_error: "enqueue")
        next false
      end

      update!(enqueued_at: Time.current, enqueue_attempts: enqueue_attempts + 1)
      true
    end
    GenerateCatalogSagaJob.set(wait: DEBOUNCE).perform_later(id, token) if enqueue
  rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError, ActiveRecord::ActiveRecordError => error
    Rails.logger.warn("Saga #{id}: enqueue #{error.class}")
    false
  end

  def claim_generation(token)
    with_lock do
      next unless generation_state == "pending" && request_token == token
      next unless generation_eligible?

      update!(generation_state: "running", started_at: Time.current)
      true
    end
  end

  def finish_generation(token, attributes = nil, series_overviews: nil, **changes)
    attributes = (attributes || {}).merge(changes)
    with_lock do
      return false unless request_token == token && generation_state == "running"
      return false unless generation_eligible?

      input = CatalogDescriptionsPolicy.for_signature(self, input_signature)
      if !input
        update!(generation_state: "failed", generation_error: "stale")
        return false
      end
      if attributes[:generation_state] == "completed" && input.is_a?(CatalogSagaContextInput)
        publications = input.series_publications(series_overviews)
        unless publications
          update!(generation_state: "failed", generation_error: "stale")
          return false
        end
        publications.each do |series, data|
          series.update!(data)
          PrepareBriefSynopsisJob.notify(series)
        end
      end
      update!(attributes)
    end
  end

  private def generation_eligible?
    return true if qualified?

    # Historical editorial content remains. Only an obsolete pending/running
    # request loses its token; recovery cannot retry it.
    if generation_state.in?(%w[pending running])
      update!(generation_state: "disabled", request_token: nil, generation_error: nil)
    end
    false
  end

  def invalidate_generation!
    update!(generation_state: "idle", request_token: nil, generation_error: nil)
  end

end
