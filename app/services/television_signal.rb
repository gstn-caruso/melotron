require "uri"

# A channel has an official destination, with an optional independently
# authorized direct stream. Neither is requested by the Rails server.
class TelevisionSignal < Data.define(:country, :name, :official_url, :stream_url, :mime_type, :youtube_id, :official_embed)
  OFFICIAL_EMBEDS = {
    "camara" => { country: "BR", name: "TV Câmara", page: "https://www.camara.leg.br/tv/como-sintonizar",
      player: "https://www2.camara.leg.br/camaranoticias/tv/embedAoVivo.html" }.freeze,
    "tvbrasil" => { country: "BR", name: "TV Brasil", page: "https://tvbrasil.ebc.com.br/webtv/",
      player: "https://aovivo.ebc.com.br/embed-tvbrasil.html" }.freeze
  }.freeze
  FORMATS = { ".m3u8" => "application/vnd.apple.mpegurl", ".mp4" => "video/mp4", ".webm" => "video/webm" }.freeze

  def self.from(row, map:, local: false)
    return unless row.is_a?(Hash) && (row.keys - %w[country name official_url stream_url youtube_id official_embed authorized]).empty?
    country = map.country(row["country"])
    name = row["name"]
    official = public_https(row["official_url"], youtube_id: row["youtube_id"])
    return unless country && name.is_a?(String) && name.valid_encoding? && name.present? && name.length <= 100 &&
      !name.match?(/[<>\p{Cc}\p{Cf}]/) && official

    return if %w[stream_url youtube_id official_embed].count { |key| row.key?(key) } > 1
    if row.key?("youtube_id")
      youtube_id = row["youtube_id"]
      return unless row["authorized"] == true && youtube_id.is_a?(String) && youtube_id.match?(/\A[A-Za-z0-9_-]{11}\z/)
    elsif row.key?("official_embed")
      official_embed = row["official_embed"]
      embed = OFFICIAL_EMBEDS[official_embed]
      return unless row["authorized"] == true && embed && embed.values_at(:country, :name, :page) == [country.code, name, official.to_s]
    elsif row.key?("stream_url")
      return unless local && row["authorized"] == true
      stream = public_https(row["stream_url"])
      mime = stream && FORMATS[File.extname(stream.path).downcase]
      return unless mime
    end
    new(country: country.code, name: name, official_url: official.to_s, stream_url: stream&.to_s, mime_type: mime, youtube_id: youtube_id, official_embed: official_embed)
  end

  def self.public_https(value, youtube_id: nil)
    return unless value.is_a?(String) && value.bytesize.between?(1, 2048) && value.ascii_only? && !value.match?(/[\\\s\p{Cc}]/)
    uri = URI.parse(value)
    return unless uri.is_a?(URI::HTTPS) && uri.port == 443 && !uri.userinfo && !uri.fragment
    if uri.query
      return unless uri.host == "www.youtube.com" && uri.path == "/watch" &&
        youtube_id.is_a?(String) && youtube_id.match?(/\A[A-Za-z0-9_-]{11}\z/) && uri.query == "v=#{youtube_id}"
    end
    host = uri.host.to_s.downcase
    return unless host.match?(/\A(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z][a-z0-9-]*\z/) &&
      !host.end_with?(".local", ".localhost", ".internal") && !host.include?("..")
    uri
  rescue URI::InvalidURIError
    nil
  end

  private_class_method :public_https

  def direct? = stream_url.present?
  def embedded? = youtube_id.present? || official_embed.present?
  def playable? = direct? || embedded?

  def embed_provider = youtube_id.present? ? "youtube" : official_embed
  def embed_reference = youtube_id || official_embed

  def frame_source
    return "https://www.youtube.com/embed/" if youtube_id.present?
    OFFICIAL_EMBEDS.fetch(official_embed).fetch(:player) if official_embed
  end

  def stream_origin = direct? ? "https://#{URI.parse(stream_url).host}" : nil
end
