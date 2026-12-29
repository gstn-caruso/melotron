require "securerandom"
require Rails.root.join("lib/melotron_codex_saga/section_protocol")

class CatalogSectionPlan < ApplicationRecord
  SURFACES = MelotronCodexSaga::SectionProtocol::SURFACES
  STATES = %w[idle pending running completed failed disabled].freeze
  RECOVERY_INTERVAL = 15.minutes
  MAX_ENQUEUE_ATTEMPTS = 3
  DEBOUNCE = 30.seconds
  PUBLICATION_PAGE_SIZE = 5

  validates :source_key, :locale, :period, presence: true
  validates :surface, inclusion: { in: SURFACES }
  validates :locale, inclusion: { in: MelotronCodexSaga::SectionProtocol::LOCALES }
  validates :state, inclusion: { in: STATES }
  validate :monthly_period

  # Bounded read-only lookup, the most recent valid edition even across a
  # failed month; controller visits never create, refresh, or enqueue a plan.
  def self.published_for(source_key:, surface:, locale:)
    contract = MelotronCodexSaga::SectionProtocol
    scope = where(source_key: source_key, surface: surface, locale: locale.to_s, published_version: contract::VERSION,
      published_model: contract::MODEL, period: ..Date.current.beginning_of_month).where.not(generated_at: nil).order(period: :desc)
    loop do
      page = scope.limit(PUBLICATION_PAGE_SIZE).pluck(:period, :published_payload)
      page.each { |_, payload| return payload if contract.valid_plan_shape?(payload) }
      return if page.size < PUBLICATION_PAGE_SIZE

      # Scope/period is unique; seek older months without loading all history.
      scope = scope.where("period < ?", page.last.first)
    end
  end

  def request_generation!(signature)
    token = with_lock do
      next if request_signature == signature

      token = SecureRandom.hex(16)
      update!(request_signature: signature, request_token: token, state: "pending", requested_at: Time.current,
        started_at: nil, enqueued_at: nil, enqueue_attempts: 0, failure: nil)
      token
    end
    ActiveRecord.after_all_transactions_commit { enqueue_generation(token) } if token
    token
  end

  def enqueue_generation(token)
    enqueue = with_lock do
      next unless state == "pending" && request_token == token
      next if enqueued_at && enqueued_at > RECOVERY_INTERVAL.ago

      if enqueue_attempts >= MAX_ENQUEUE_ATTEMPTS
        update!(state: "failed", failure: "enqueue")
        next
      end
      update!(enqueue_attempts: enqueue_attempts + 1, enqueued_at: Time.current)
      true
    end
    GenerateCatalogSectionPlanJob.set(wait: DEBOUNCE).perform_later(id, token) if enqueue
  rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError, ActiveRecord::ActiveRecordError => error
    Rails.logger.warn("Diseño de sección: fallo de encolado #{error.class}")
    false
  end

  def claim(token)
    with_lock do
      next false unless state == "pending" && request_token == token

      update!(state: "running", started_at: Time.current)
      true
    end
  end

  def finish(token, attributes)
    with_lock do
      next false unless state == "running" && request_token == token

      update!(attributes)
      true
    end
  end

  # The final shared inventory read occurs inside the same publication lock.
  # No provider call happens here. A stale or superseded result never writes.
  def publish(token, signature, payload)
    with_lock do
      next false unless state == "running" && request_token == token
      if request_signature != signature || yield != signature
        update!(state: "failed", failure: "stale")
        next false
      end

      contract = MelotronCodexSaga::SectionProtocol
      update!(state: "completed", failure: nil, published_payload: payload, published_version: contract::VERSION,
        published_signature: signature, published_model: contract::MODEL, generated_at: Time.current)
      true
    end
  end

  private

  def monthly_period
    errors.add(:period, :invalid) if period && period.day != 1
  end
end
