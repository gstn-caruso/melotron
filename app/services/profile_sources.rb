require "csv"
require "digest"
require "json"
require "net/http"
require "nokogiri"
require "uri"

class ProfileSources
  class Error < StandardError; end

  LASTFM = "https://ws.audioscrobbler.com/2.0/".freeze
  LETTERBOXD_USER = /\A[a-zA-Z0-9_]{1,40}\z/
  LASTFM_USER = /\A[a-zA-Z0-9_-]{1,50}\z/
  IMPORT_TYPES = %w[ratings watched watchlist diary reviews comments].freeze

  def initialize(profile)
    @profile = profile
  end

  def sync_lastfm(username = @profile.lastfm_name)
    raise Error, I18n.t("messages.lastfm_username") unless LASTFM_USER.match?(username.to_s)
    raise Error, I18n.t("messages.lastfm_require_key") if @profile.lastfm_api_key.blank?

    data = lastfm_request(method: "user.getTopArtists", user: username, period: "12month", limit: 40)
    artists = Array(data.dig("topartists", "artist")).filter_map { |artist| artist["name"].presence }
    @profile.update!(lastfm_name: username, lastfm_artists: artists, lastfm_synced_at: Time.current)
  end

  def authenticate_lastfm(token)
    raise Error, I18n.t("messages.lastfm_require_secret") unless @profile.lastfm_auth?

    fields = { api_key: @profile.lastfm_api_key, method: "auth.getSession", token: token }
    signature = fields.sort.map { |key, value| "#{key}#{value}" }.join + @profile.lastfm_api_secret
    data = lastfm_request(**fields, api_sig: Digest::MD5.hexdigest(signature))
    sync_lastfm(data.dig("session", "name"))
  end

  def sync_letterboxd(username = @profile.letterboxd_name)
    raise Error, I18n.t("messages.letterboxd_bad_username") unless LETTERBOXD_USER.match?(username.to_s)

    xml = Nokogiri::XML(download(URI("https://letterboxd.com/#{username}/rss/"))) { |options| options.strict.nonet }
    feed_items = xml.xpath("/rss/channel/item")
    entries = feed_items.filter_map do |item|
      title = item.at_xpath("./*[local-name()='filmTitle']")&.text&.strip
      next if title.blank?

      entry(title, item.at_xpath("./*[local-name()='filmYear']")&.text,
        item.at_xpath("./*[local-name()='memberRating']")&.text)
    end
    reviews = feed_items.filter_map { |item| LetterboxdItems.review_from_feed(item) }.uniq
    @profile.with_lock do
      changed_account = @profile.letterboxd_name.present? && !@profile.letterboxd_name.casecmp?(username)
      imported = changed_account ? {} : @profile.letterboxd_import
      @profile.integration_items.where(provider: "letterboxd").delete_all if changed_account
      @profile.update!(letterboxd_name: username, letterboxd_feed: entries,
        letterboxd_synced_at: Time.current, letterboxd_import: imported)
      replace_letterboxd_items("rss", reviews)
    end
  rescue Nokogiri::XML::SyntaxError
    raise Error, I18n.t("messages.letterboxd_bad_feed")
  end

  def import_letterboxd(upload)
    raise Error, I18n.t("messages.letterboxd_choose_csv") unless upload.respond_to?(:original_filename)
    raise Error, I18n.t("messages.csv_too_large") if upload.size > 5.megabytes

    type = File.basename(upload.original_filename.downcase, ".csv")
    raise Error, I18n.t("messages.letterboxd_csv_kind") unless IMPORT_TYPES.include?(type)

    csv = CSV.parse(upload.read.force_encoding(Encoding::UTF_8).scrub.delete_prefix("\uFEFF"), headers: true)
    if type == "comments"
      comments = LetterboxdItems.from_csv(csv, "comment")
      @profile.with_lock { replace_letterboxd_items("comments_csv", comments) }
      return comments.size
    end

    raise Error, I18n.t("messages.letterboxd_csv_columns") unless %w[Name Year].all? { |header| csv.headers.include?(header) }

    entries = csv.filter_map do |row|
      next if row["Name"].blank?

      entry(row["Name"], row["Year"], row["Rating"])
    end
    reviews = LetterboxdItems.from_csv(csv, "review") if type == "reviews"
    @profile.with_lock do
      @profile.update!(letterboxd_import: @profile.letterboxd_import.merge(type => entries))
      replace_letterboxd_items("reviews_csv", reviews) if reviews
    end
    entries.size
  rescue CSV::MalformedCSVError
    raise Error, I18n.t("messages.bad_csv")
  end

  private

  def replace_letterboxd_items(origin, records)
    stored = @profile.integration_items.where(provider: "letterboxd", origin: origin)
    stored.delete_all
    records.each_slice(200) { |batch| stored.insert_all!(batch) }
  end

  def entry(title, year, rating)
    { "title" => title, "year" => year.to_i, "rating" => rating.to_f.clamp(0, 5) }
  end

  def lastfm_request(**parameters)
    uri = URI(LASTFM)
    uri.query = URI.encode_www_form({ api_key: @profile.lastfm_api_key, format: "json" }.merge(parameters))
    data = JSON.parse(download(uri))
    raise Error, I18n.t("messages.lastfm_rejected") if data["error"]

    data
  rescue JSON::ParserError
    raise Error, I18n.t("messages.lastfm_bad_data")
  end

  def download(uri)
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 8) do |http|
      request = Net::HTTP::Get.new(uri)
      request["User-Agent"] = "Melotron/1.0"
      buffer = +""
      http.request(request) do |response|
        raise Error, I18n.t("messages.consult_failed", host: uri.host) unless response.is_a?(Net::HTTPSuccess)

        response.read_body do |chunk|
          buffer << chunk
          raise Error, I18n.t("messages.response_too_large", host: uri.host) if buffer.bytesize > 2.megabytes
        end
      end
      buffer
    end
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError
    raise Error, I18n.t("messages.connection_failed", host: uri.host)
  end
end
