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

  def film_for(item)
    if item.tmdb_id&.positive?
      begin
        return get("/film/tmdb:#{item.tmdb_id}")
      rescue NotFound
        # Older entries may have only title and year.
      end
    end

    names = [item.original_title, item.title].compact.uniq
    if item.year
      matches = names.flat_map do |title|
        result = get("/search", input: title, include: "FilmSearchItem", perPage: 20)
        Array(result["items"]).filter_map { |result_item| result_item["film"] }
      end.uniq { |film| film["id"] }
      normalized_names = names.map { |title| MediaText.normalize(title) }
      matches.select! do |film|
        film["releaseYear"].to_i == item.year && normalized_names.include?(MediaText.normalize(film["name"]))
      end
      return matches.first if matches.one?
    end
    raise Error, I18n.t("messages.letterboxd_no_film")
  end

  def reviews(film_id, cursor: nil)
    get("/log-entries", film: lid(film_id), where: "HasReview", sort: "ReviewPopularity", perPage: 8, cursor: cursor)
  end

  def comments(review_id, cursor: nil)
    get("/log-entry/#{lid(review_id)}/comments", perPage: 20, cursor: cursor)
  end

  def statistics(film_id)
    get("/film/#{lid(film_id)}/statistics")
  end

  def publish(item, activity)
    bearer = access_token
    member_id = @profile.letterboxd_oauth.fetch("member_id")
    publication = activity.letterboxd_publication
    publication = {} if publication["member_id"] != member_id
    film_id = lid(publication["film_id"] || film_for(item)["id"])

    if activity.review.present?
      html = ERB::Util.html_escape(activity.review).gsub(/\r?\n/, "<br>")
      data = { review: { text: html, containsSpoilers: activity.review_spoilers } }
      if publication["review_id"]
        data[:rating] = activity.rating
        result = request(:patch, "/log-entry/#{lid(publication["review_id"])}", bearer: bearer, json: data)
        if Array(result["messages"]).any? { |message| message["type"] == "Error" }
          raise Error, I18n.t("messages.letterboxd_edit_rejected")
        end
      else
        data[:filmId] = film_id
        data[:diaryDetails] = { diaryDate: (activity.completed_at || activity.played_at).to_date.iso8601 }
        data[:rating] = activity.rating if activity.rating
        result = request(:post, "/log-entries", bearer: bearer, json: data)
        publication["review_id"] = lid(result["id"])
      end
    elsif activity.rating
      request(:patch, "/me/rate/#{film_id}", bearer: bearer, json: { rating: activity.rating })
    else
      raise Error, I18n.t("messages.letterboxd_save_first")
    end
    activity.update!(letterboxd_publication: publication.merge("member_id" => member_id, "film_id" => film_id))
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

  def access_token
    raise Error, I18n.t("messages.letterboxd_connect_first") unless self.class.connected?(@profile)

    grant = @profile.letterboxd_oauth
    return grant["access_token"] if grant["expires_at"].to_i > 30.seconds.from_now.to_i

    @profile.with_lock do
      grant = @profile.letterboxd_oauth
      return grant["access_token"] if grant["expires_at"].to_i > 30.seconds.from_now.to_i
      raise Error, I18n.t("messages.letterboxd_reconnect") if grant["refresh_token"].blank?

      grant = grant.merge(get_token(grant_type: "refresh_token", refresh_token: grant["refresh_token"]))
      @profile.update!(letterboxd_oauth: grant)
      grant["access_token"]
    end
  end

  def get(path, **query)
    request(:get, path, bearer: access_token, query: query.compact)
  end

  def lid(value)
    return value if LID.match?(value.to_s)

    raise Error, I18n.t("messages.letterboxd_bad_id")
  end

  def request(method, path, bearer: nil, query: {}, form: nil, json: nil)
    uri = URI("#{BASE}#{path}")
    uri.query = URI.encode_www_form(query) if query.present?
    type = { get: Net::HTTP::Get, post: Net::HTTP::Post, patch: Net::HTTP::Patch }.fetch(method)
    request = type.new(uri, "Accept" => "application/json", "User-Agent" => "Melotron/1.0")
    request["Authorization"] = "Bearer #{bearer}" if bearer
    request.set_form_data(form) if form
    if json
      request["Content-Type"] = "application/json"
      request.body = json.to_json
    end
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
