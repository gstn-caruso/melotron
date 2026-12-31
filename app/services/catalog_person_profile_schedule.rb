# A bounded checkpoint of attempted people, not a record of their metadata
# freshness. The caller holds the ordinary provider lock.
class CatalogPersonProfileSchedule
  PRIORITIES = [0, 1, 0, 2].freeze # new biographies have twice the opportunity

  def self.valid_checkpoint?(data)
    data.is_a?(Hash) && data.keys.sort == %w[after slot] &&
      data["slot"].is_a?(Integer) && (0...PRIORITIES.size).cover?(data["slot"]) &&
      data["after"].is_a?(Hash) && (data["after"].keys - PRIORITIES.map(&:to_s)).empty? &&
      data["after"].values.all? { |qid| CatalogPersonIdentityFacts.qid?(qid) }
  end

  def initialize(data = nil, &persist_attempt)
    @persist_attempt = persist_attempt
    @slot, @after = self.class.valid_checkpoint?(data) ? [data.fetch("slot"), data.fetch("after").dup] : [0, {}]
  end

  def checkpoint
    { "slot" => @slot, "after" => @after.dup }
  end

  # Consume an eligible candidate before its attempt, not only on success.
  # QID ordering remains stable even when the shelves reorder or a previous
  # candidate disappears. The initial turn uses the existing featured order.
  def take(pending)
    PRIORITIES.size.times do |offset|
      slot = (@slot + offset) % PRIORITIES.size
      priority = PRIORITIES.fetch(slot)
      eligible = pending.select { |_, candidate_priority| candidate_priority == priority }
      next if eligible.empty?
      previous = @after[priority.to_s]
      chosen = eligible.first
      if previous
        ordered = eligible.sort_by { |identity, _| identity.id }
        chosen = ordered.find { |identity, _| identity.id > previous } || ordered.first
      end
      identity = chosen.first
      @after[priority.to_s] = identity.id
      @slot = (slot + 1) % PRIORITIES.size
      @persist_attempt&.call(checkpoint)
      pending.delete(chosen)
      return identity
    end
    nil
  end
end
