require "nokogiri"
require "uri"

class LetterboxdFeedReader
  USERNAME = /\A[a-zA-Z0-9_]{1,40}\z/
  Feed = Data.define(:entries, :reviews)

  def initialize(download: ProfileSourceDownload.new)
    @download = download
  end

  def fetch(username)
    raise ProfileSourceError, I18n.t("messages.letterboxd_bad_username") unless USERNAME.match?(username.to_s)

    parse(@download.call(URI("https://letterboxd.com/#{username}/rss/")))
  end

  def parse(contents)
    xml = Nokogiri::XML(contents) { |options| options.strict.nonet }
    feed_items = xml.xpath("/rss/channel/item")
    entries = feed_items.filter_map do |item|
      title = item.at_xpath("./*[local-name()='filmTitle']")&.text&.strip
      next if title.blank?

      LetterboxdItems.profile_entry(title, item.at_xpath("./*[local-name()='filmYear']")&.text,
        item.at_xpath("./*[local-name()='memberRating']")&.text)
    end
    reviews = feed_items.filter_map { |item| LetterboxdItems.review_from_feed(item) }.uniq
    Feed.new(entries: entries, reviews: reviews)
  rescue Nokogiri::XML::SyntaxError
    raise ProfileSourceError, I18n.t("messages.letterboxd_bad_feed")
  end
end
