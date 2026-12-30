module MelotronPerformance
  # Fixed, low-memory explicit bucket histogram. Quantiles are bucket upper
  # bounds, not interpolated samples. Infinity is represented by nil in UI.
  class Histogram
    SECONDS = [0.005, 0.01, 0.025, 0.05, 0.075, 0.1, 0.15, 0.25, 0.5, 0.75, 1, 2.5, 5, 10, 30, 60, 120, 300, 900, 3600].freeze
    COUNTS = [0, 1, 2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000].freeze
    attr_reader :bounds, :buckets, :count, :sum

    def initialize(bounds = SECONDS)
      @bounds = bounds
      @buckets = Array.new(bounds.size + 1, 0)
      @count = 0
      @sum = 0.0
    end

    def observe(value)
      return unless value.is_a?(Numeric) && value.finite? && value >= 0

      index = bounds.bsearch_index { |bound| bound >= value } || bounds.size
      @buckets[index] += 1
      @count += 1
      @sum += value
    end

    def merge!(other)
      @buckets = buckets.zip(other.buckets).map { |left, right| left + right }
      @count += other.count
      @sum += other.sum
      self
    end

    def quantile(percent)
      return if count.zero?

      target = (count * percent).ceil
      cumulative = 0
      buckets.each_with_index do |number, index|
        cumulative += number
        return bounds[index] if cumulative >= target
      end
      nil
    end

    def summary
      { count: count, sum: sum, p50: quantile(0.5), p95: quantile(0.95), upper_bound: bounds.last }
    end

    def copy
      self.class.new(bounds).merge!(self)
    end
  end
end
