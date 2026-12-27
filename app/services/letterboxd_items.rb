require "nokogiri"
require "time"
require "uri"

module LetterboxdItems
  DOMAINS = %w[letterboxd.com www.letterboxd.com boxd.it].freeze

  def self.profile_entry(title, year, rating)
    { "title" => title, "year" => year.to_i, "rating" => rating.to_f.clamp(0, 5) }
  end

  def self.review_from_feed(item)
    return unless item.at_xpath("./guid")&.text&.start_with?("letterboxd-review-")

    title = item.at_xpath("./*[local-name()='filmTitle']")&.text&.strip
    html = item.at_xpath("./description")&.text
    body = review_text(html)
    return if title.blank? || body.blank?

    { kind: "review", title: title, body: body, url: official_url(item.at_xpath("./link")&.text),
      occurred_at: published_at(item.at_xpath("./pubDate")&.text) }
  end

  def self.from_csv(csv, kind)
    columns = csv.headers.compact.index_by { |name| name.strip.downcase }
    text_columns = kind == "review" ? %w[review] : %w[comment text content body]
    text_column = text_columns.filter_map { |name| columns[name] }.first
    raise ProfileSourceError, I18n.t("messages.letterboxd_csv_body") unless text_column

    title_column = columns["name"] || columns["title"]
    link_column = columns["letterboxd uri"] || columns["url"] || columns["link"]
    csv.filter_map do |row|
      body = row[text_column].to_s.strip
      next if body.blank?

      title = row[title_column].to_s.strip if title_column
      url = official_url(row[link_column]) if link_column
      date = columns["date"] && row[columns.fetch("date")]
      { kind: kind, title: title.presence || "",
        body: body, url: url, occurred_at: csv_date(date) }
    end.uniq
  end

  def self.review_text(html)
    fragment = Nokogiri::HTML5.fragment(html.to_s)
    fragment.css("script, style, img").remove
    fragment.css("p, br, li, blockquote").each do |node|
      node.after(Nokogiri::XML::Text.new("\n", fragment.document))
    end
    fragment.text.strip
  end

  def self.official_url(value)
    uri = URI.parse(value.to_s.strip)
    uri.to_s if uri.is_a?(URI::HTTP) && DOMAINS.include?(uri.host.to_s.downcase) && uri.userinfo.nil?
  rescue URI::InvalidURIError
    nil
  end

  def self.published_at(value)
    Time.rfc2822(value.to_s)
  rescue ArgumentError
    nil
  end

  def self.csv_date(value)
    date = Date.iso8601(value.to_s)
    Time.local(date.year, date.month, date.day)
  rescue ArgumentError
    nil
  end

  private_class_method :published_at, :csv_date
end
