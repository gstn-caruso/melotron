require Rails.root.join("lib/melotron_performance/prometheus_text")

class PerformanceReport
  attr_reader :window, :process, :queue, :research, :research_usage

  def initialize(registry: MelotronPerformance.registry)
    @registry = registry
    @window = registry.snapshot
    @process = PerformanceProcessSnapshot.read
    @queue = PerformanceQueueSnapshot.read
    @research_usage = PerformanceResearchSnapshot.read
    @research = PublicWorkResearch.group(:state).count.slice("idle", "running", "completed", "failed")
  end

  def self.metrics
    MelotronPerformance::PrometheusText.new(MelotronPerformance.registry, process: PerformanceProcessSnapshot.read,
      queue: PerformanceQueueSnapshot.read, research_usage: PerformanceResearchSnapshot.read, research: PublicWorkResearch.group(:state).count.slice("idle", "running", "completed", "failed")).render
  end

  def cache_hit_rate
    hits = window.fetch(:counters).fetch(:cache_hits, 0)
    misses = window.fetch(:counters).fetch(:cache_misses, 0)
    hits.fdiv(hits + misses) if hits + misses > 0
  end
end
