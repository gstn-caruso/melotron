require "digest"
require "json"
require "uri"

class LastfmProfileClient
  ENDPOINT = "https://ws.audioscrobbler.com/2.0/".freeze
  USERNAME = /\A[a-zA-Z0-9_-]{1,50}\z/

  def initialize(api_key:, api_secret:, download: ProfileSourceDownload.new)
    @api_key = api_key
    @api_secret = api_secret
    @download = download
  end

  def top_artists(username)
    raise ProfileSourceError, I18n.t("messages.lastfm_username") unless USERNAME.match?(username.to_s)
    raise ProfileSourceError, I18n.t("messages.lastfm_require_key") if @api_key.blank?

    data = request(method: "user.getTopArtists", user: username, period: "12month", limit: 40)
    Array(data.dig("topartists", "artist")).filter_map { |artist| artist["name"].presence }
  end

  def authenticate(token)
    unless @api_key.present? && @api_secret.present?
      raise ProfileSourceError, I18n.t("messages.lastfm_require_secret")
    end

    fields = { api_key: @api_key, method: "auth.getSession", token: token }
    signature = fields.sort.map { |key, value| "#{key}#{value}" }.join + @api_secret
    data = request(**fields, api_sig: Digest::MD5.hexdigest(signature))
    data.dig("session", "name")
  end

  private

  def request(**parameters)
    uri = URI(ENDPOINT)
    uri.query = URI.encode_www_form({ api_key: @api_key, format: "json" }.merge(parameters))
    data = JSON.parse(@download.call(uri))
    raise ProfileSourceError, I18n.t("messages.lastfm_rejected") if data["error"]

    data
  rescue JSON::ParserError
    raise ProfileSourceError, I18n.t("messages.lastfm_bad_data")
  end
end
