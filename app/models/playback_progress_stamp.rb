PlaybackProgressStamp = Data.define(:session, :sequence) do
  def self.parse(session, sequence)
    return unless session.to_s.match?(/\A[0-9a-f]{32}\z/) && sequence.to_s.match?(/\A\d+\z/)

    number = Integer(sequence, exception: false)
    new(session.to_s, number) if number && (1..9_007_199_254_740_991).cover?(number)
  end

  def newer_than?(other)
    !other || session != other.session || sequence > other.sequence
  end
end
