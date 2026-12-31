# The bundled list contains official pages only. A local operator can add
# public URLs explicitly authorized for playback, without a deploy or fetch.
class TelevisionChannels
  MAX_BYTES = 256.kilobytes
  MAX_CHANNELS = 512

  def initialize(map:, bundled: Rails.root.join("config/tv/channels.json"), local: Rails.root.join("storage/tv_channels.json"))
    @map = map
    @configuration_problem = false
    rows = read(bundled)
    channels = parse(rows, local: false).index_by { |channel| key(channel) }
    parse(read(local, optional: true), local: true).each do |channel|
      existing = channels[key(channel)]
      if existing && existing.name != channel.name
        @configuration_problem = true
        next
      end
      channels[key(channel)] = channel
    end
    @channels_by_country = channels.values.group_by(&:country).freeze
  end

  def for(country) = @channels_by_country.fetch(country.code, []).sort_by { |channel| channel.playable? ? 0 : 1 }

  def any_for?(country) = @channels_by_country.key?(country.code)

  def any_playable_for?(country) = @channels_by_country.fetch(country.code, []).any?(&:playable?)

  def configuration_problem? = @configuration_problem

  private

  def key(channel) = [channel.country, channel.official_url]

  def read(path, optional: false)
    bytes = File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
      return invalid unless file.stat.file? && file.stat.size <= MAX_BYTES
      file.read(MAX_BYTES + 1)
    end
    return invalid unless bytes.is_a?(String) && bytes.bytesize <= MAX_BYTES
    rows = JSON.parse(bytes)
    rows.is_a?(Array) && rows.size <= MAX_CHANNELS ? rows : invalid
  rescue Errno::ENOENT
    optional ? [] : invalid
  rescue SystemCallError, IOError, JSON::ParserError, EncodingError
    invalid
  end

  def parse(rows, local:)
    rows.filter_map do |row|
      channel = TelevisionChannel.from(row, map: @map, local: local)
      @configuration_problem = true unless channel
      channel
    end
  end

  def invalid
    @configuration_problem = true
    []
  end
end
