require "net/http"

class LetterboxdApi
  class Error < StandardError; end
  class NotFound < Error; end

  BASE = "https://api.letterboxd.com/api/v0".freeze
  LID = /\A[a-zA-Z0-9]{1,40}\z/

  def self.configured?
    ENV["MELOTRON_LETTERBOXD_CLIENT_ID"].present? && ENV["MELOTRON_LETTERBOXD_CLIENT_SECRET"].present?
  end

  def self.connected?(profile)
    configured? && profile.password_digest? && profile.letterboxd_oauth["access_token"].present?
  end

  def initialize(profile)
    @profile = profile
  end

  def authorization_url(callback, state)
    query = URI.encode_www_form(client_id: credentials.fetch(:client_id), response_type: "code",
      redirect_uri: callback, scope: "content:modify oauth:refresh", state: state)
    "#{BASE}/auth/authorize?#{query}"
  end

  def connect(code, callback)
    grant = get_token(grant_type: "authorization_code", code: code, redirect_uri: callback)
    member = request(:get, "/me", bearer: grant["access_token"])["member"]
    unless member.is_a?(Hash) && LID.match?(member["id"].to_s)
      raise Error, I18n.t("messages.letterboxd_bad_account")
    end

    @profile.update!(letterboxd_oauth: grant.merge("member_id" => member["id"], "username" => member["username"]))
  end

  private

  def credentials
    raise Error, I18n.t("messages.letterboxd_unconfigured") unless self.class.configured?

    { client_id: ENV.fetch("MELOTRON_LETTERBOXD_CLIENT_ID"), client_secret: ENV.fetch("MELOTRON_LETTERBOXD_CLIENT_SECRET") }
  end

  def get_token(**fields)
    data = request(:post, "/auth/token", form: credentials.merge(fields))
    raise Error, I18n.t("messages.letterboxd_bad_token") if data["access_token"].blank?

    data.slice("access_token", "refresh_token").merge("expires_at" => Time.current.to_i + data["expires_in"].to_i)
  end

  def request(method, path, bearer: nil, form: nil)
    uri = URI("#{BASE}#{path}")
    type = { get: Net::HTTP::Get, post: Net::HTTP::Post }.fetch(method)
    request = type.new(uri, "Accept" => "application/json", "User-Agent" => "Melotron/1.0")
    request["Authorization"] = "Bearer #{bearer}" if bearer
    request.set_form_data(form) if form
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 4, read_timeout: 6) do |http|
      http.request(request)
    end
    case response.code.to_i
    when 200..299 then response.body.present? ? JSON.parse(response.body) : {}
    when 401 then raise Error, I18n.t("messages.letterboxd_reauthorize")
    when 403 then raise Error, I18n.t("messages.letterboxd_forbidden")
    when 404 then raise NotFound, I18n.t("messages.letterboxd_not_found")
    else raise Error, I18n.t("messages.letterboxd_http_error", status: response.code)
    end
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError, JSON::ParserError
    raise Error, I18n.t("messages.letterboxd_network")
  end
end
