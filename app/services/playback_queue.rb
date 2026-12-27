class PlaybackQueue
  def initialize(ids)
    @ids = ids
  end

  def next_after(item)
    index = @ids.index(item.id)
    @ids[index + 1] if index
  end
end
