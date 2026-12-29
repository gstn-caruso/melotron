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

  def cover_member(entries = visible_members)
    artwork = Hash.new { |cache, member| cache[member] = CatalogSagaArtwork.new(member.entry).route_params.present? }
    manual = entries.find { |member| member.reference == manual_cover_reference }
    return manual if manual && artwork[manual]

    works = entries.select { |member| %w[series movie].include?(member.role) }
    # Match the displayed franchise name, never a title substring: a sequel
    # or spin-off is not the eponymous work merely because it shares words.
    name = cover_title(display_title)
    exact, alternate = works.partition { |member| cover_title(member.entry.display_title) == name }
    alternate = alternate.select do |member|
      name.present? && name.sub(/\Athe /, "") == cover_title(member.entry.display_title).sub(/\Athe /, "")
    end
    matching = name.present? ? exact + alternate : []
    editorial = works.find { |member| member.reference == cover_reference }
    matching.find { |member| artwork[member] } ||
      (editorial if editorial && artwork[editorial]) ||
      works.find { |member| artwork[member] } || entries.find { |member| artwork[member] } ||
      matching.first || editorial || works.find { |member| member.role == "series" } || works.first || entries.first
  end

  # New discovery requests are staged with the index transaction, then dispatched
  # only after commit. Re-indexing identical members cannot create another request.
  def request_generation!(force: false, enabled: CatalogSagaEditorial.model.enabled?)
    token = with_lock do
      signature = CatalogSagaEditorialInput.new(self).signature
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

      update!(generation_state: "running", started_at: Time.current)
      true
    end
  end

  def finish_generation(token, attributes)
    with_lock do
      return false unless request_token == token && generation_state == "running"

      if CatalogSagaEditorialInput.new(self).signature != input_signature
        update!(generation_state: "failed", generation_error: "stale")
        return false
      end
      update!(attributes)
    end
  end

  def invalidate_generation!
    update!(generation_state: "idle", request_token: nil, generation_error: nil)
  end

  private

  def cover_title(value)
    value.to_s.unicode_normalize(:nfkc).downcase.gsub(/[^\p{L}\p{N}]+/, " ").strip
  end
end
