require Rails.root.join("lib/melotron_codex_saga/context_protocol")

# Explicit pilot independent of legacy saga editorial requests.
class CatalogDescriptionsPolicy
  def self.pilot
    values = ENV.fetch("MELOTRON_LUNA_CONTEXT_PILOT", "").split(",").map(&:strip).reject(&:empty?)
    MelotronCodexSaga::ContextProtocol.pilot_references(values)
  end

  def self.enabled?
    ENV["MELOTRON_LUNA_CONTEXT_ENABLED"] == "1" && pilot.any?
  end

  def self.saga_reference(saga) = "saga:#{saga.id}"

  def self.context_input(saga)
    return unless enabled? && pilot.include?(saga_reference(saga))

    refs = pilot.grep(/\Acollection:/).select do |reference|
      owner = owning_saga(saga.source_key, reference)
      owner&.id == saga.id
    end
    CatalogSagaContextInput.new(saga, series_refs: refs)
  end

  def self.for_request(saga)
    context_input(saga) || CatalogSagaEditorialInput.new(saga)
  end

  # Pending v1 tokens retain their exact membership signature even after the
  # pilot is enabled. Disabling v2 does not authorize an implicit v1 retry.
  def self.for_signature(saga, signature)
    legacy = CatalogSagaEditorialInput.new(saga)
    return legacy if legacy.signature == signature

    context = context_input(saga)
    context if context && context.signature == signature
  end
  def self.standalone_allowed?(series)
    return false unless enabled? && series && series.kind == "series" &&
      pilot.include?("collection:#{series.id}") && SeriesSynopsis.new(series).supported?

    # Prefer one combined saga request instead of scheduling a second Luna
    # call for an explicitly authorized series covered by that saga.
    owning_saga(series.source_key, "collection:#{series.id}").nil?
  end

  # Deterministic ownership prevents two authorized sagas from each asking
  # Luna to describe the same series. This examines only explicit pilot refs.
  def self.owning_saga(source_key, series_reference)
    saga_ids = pilot.grep(/\Asaga:/).map { |ref| ref.delete_prefix("saga:") }
    CatalogSaga.in_source_key(source_key).where(id: saga_ids).order(:id).find do |saga|
      saga.qualified? && saga.visible_members.any? { |member| member.role == "series" && member.reference == series_reference }
    end
  end
  private_class_method :owning_saga

  def self.notify_source(source_key)
    return unless enabled? && CatalogSagaEditorial.model.enabled?

    ActiveRecord.after_all_transactions_commit do
      pilot.each do |reference|
        begin
          type, id = reference.split(":", 2)
          if type == "saga"
            CatalogSaga.in_source_key(source_key).find_by(id: id)&.request_generation!
          else
            series = MediaCollection.in_source_key(source_key).find_by(id: id, kind: "series")
            SeriesSynopsis.new(series).request if standalone_allowed?(series)
          end
        rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError, ActiveRecord::ActiveRecordError => error
          Rails.logger.warn("Catalog descriptions: enqueue #{error.class}")
        end
      end
    end
  end

end
