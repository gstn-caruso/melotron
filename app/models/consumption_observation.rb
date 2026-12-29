ConsumptionObservation = Data.define(:id, :months) do
  def self.parse(input, now: Time.current)
    return unless (input.is_a?(Hash) || input.is_a?(ActionController::Parameters)) && input[:id].is_a?(String) && input[:id].match?(/\A[0-9a-f]{32}\z/)
    totals = input[:months]
    return unless (totals.is_a?(Hash) || totals.is_a?(ActionController::Parameters)) && totals.keys.size <= 2

    current = now.utc.to_date.beginning_of_month
    months = {}
    totals.each_pair do |key, value|
      return unless key.to_s.match?(/\A\d{4}-(0[1-9]|1[012])-01\z/)
      date = Date.iso8601(key.to_s)
      return unless date && [current, current.prev_month].include?(date) && date.iso8601 == key
      return unless value.is_a?(Integer) && value.positive? && value <= (date.next_month - date).to_i * 86_400_000

      months[date] = value
    end
    new(input[:id], months.freeze)
  end
end
