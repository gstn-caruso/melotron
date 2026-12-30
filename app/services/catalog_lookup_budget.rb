require "time"
require "timeout"

# One daily/bootstrap run shares quotas across all adapters and stops a host
# after throttling. Cooldowns are persisted independently of catalogue data.
class CatalogLookupBudget
  class Deferred < CatalogMetadataClient::Unavailable; end
  HOST_GROUPS = {
    "query.wikidata.org" => "wikidata", "www.wikidata.org" => "wikidata",
    "commons.wikimedia.org" => "wikidata",
    "es.wikipedia.org" => "wikipedia", "en.wikipedia.org" => "wikipedia",
    "musicbrainz.org" => "musicbrainz", "v3.cinemeta.strem.io" => "cinemeta", "cinemeta-live.strem.io" => "cinemeta"
  }.freeze

  attr_reader :counts, :cooldowns

  def initialize(client: CatalogMetadataClient.new, limits:, seconds:, total_limit: nil, cooldowns: {}, clock: -> { Time.current }, monotonic: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, sleeper: ->(delay) { sleep(delay) })
    @client, @limits, @cooldowns, @clock, @monotonic, @sleeper = client, limits, cooldowns.dup, clock, monotonic, sleeper
    @deadline = monotonic.call + seconds
    @total_limit = total_limit || limits.values.sum
    @counts = Hash.new(0)
    @next_request = 0
  end

  def get(url, **parameters)
    lookup(url) { @client.get(url, **parameters) }
  end

  def get_image(url)
    lookup(url, image: true) { @client.get_image(url) }
  end

  def get_unscaled_image(image)
    raise Deferred, "Lookup host unsupported" unless image.is_a?(CommonsUnscaledImage) && image.valid?

    lookup(image.url, unscaled: image) { @client.get_unscaled_image(image) }
  end

  def lookup(url, image: false, unscaled: nil)
    uri = URI.parse(url)
    if unscaled
      group = "wikidata" if unscaled.valid? && unscaled.url == url
    elsif image
      group = "wikidata" if CommonsThumbnail.valid?(uri)
    else
      group = HOST_GROUPS[uri.host] if uri.is_a?(URI::HTTPS) && uri.userinfo.nil? && uri.port == 443
    end
    raise Deferred, "Lookup host unsupported" unless group && @limits.key?(group)
    raise Deferred, "#{group}: daily quota or cooldown" unless available?(group)

    delay = @next_request - @monotonic.call
    @sleeper.call(delay) if delay.positive?
    raise Deferred, "#{group}: daily deadline" unless available?(group)

    @counts[group] += 1
    @next_request = @monotonic.call + 1.1
    data = Timeout.timeout([@deadline - @monotonic.call, 25.0].min) { yield }
    if group == "musicbrainz" && data.is_a?(Hash) && data["error"].to_s.match?(/currently busy/i)
      @cooldowns[group] = @clock.call.to_i + 1.hour.to_i
      raise Deferred, "#{group}: provider cooldown"
    end
    data
  rescue Timeout::Error
    raise CatalogMetadataClient::Unavailable, "#{group}: request deadline"
  rescue CatalogMetadataClient::Unavailable => error
    if group && [429, 503].include?(error.status)
      @cooldowns[group] = (@clock.call.to_i + retry_delay(error))
      # Deliberately stop this provider, including internal retry loops.
      raise Deferred, "#{group}: provider cooldown"
    end
    raise
  end

  private :lookup

  def available?(group)
    @counts[group] < @limits.fetch(group, 0) && @counts.values.sum < @total_limit && @monotonic.call < @deadline && @cooldowns.fetch(group, 0).to_i <= @clock.call.to_i
  end

  private

  def retry_delay(error)
    raw = error.retry_after.to_s
    seconds = if raw.match?(/\A\d{1,9}\z/)
      raw.to_i
    elsif raw.present?
      [Time.httpdate(raw).to_i - @clock.call.to_i, 0].max rescue nil
    end
    [seconds || 1.hour.to_i, 1.hour.to_i].max
  end
end
