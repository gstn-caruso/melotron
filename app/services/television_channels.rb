# Only enabled channels are visible; each still passes the same strict signal
# contract on read, so an invalid row cannot open an arbitrary player.
class TelevisionChannels
  def initialize(map:)
    @configuration_problem = false
    channels = TelevisionChannel.enabled.order(:id).filter_map do |channel|
      signal = channel.signal(map: map)
      @configuration_problem = true unless signal
      signal
    end
    @channels_by_country = channels.group_by(&:country).freeze
  end

  def for(country) = @channels_by_country.fetch(country.code, []).sort_by { |channel| channel.playable? ? 0 : 1 }
  def any_playable_for?(country) = @channels_by_country.fetch(country.code, []).any?(&:playable?)
  def configuration_problem? = @configuration_problem
end
