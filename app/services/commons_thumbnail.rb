require "digest/md5"
require "uri"

# Commons may serve its canonical thumbnail through either Wikimedia media
# host and round 480px to 500px. Match the exact filename, hash and size.
class CommonsThumbnail
  HOSTS = %w[upload.wikimedia.org thumb.wikimedia.org].freeze
  WIDTHS = %w[480px 500px].freeze

  def self.valid?(url, filename: nil)
    uri = url.is_a?(URI::HTTPS) ? url : URI.parse(url.to_s)
    return false unless uri.is_a?(URI::HTTPS) && HOSTS.include?(uri.host) && uri.port == 443 &&
      uri.userinfo.nil? && uri.query.nil? && uri.fragment.nil?
    raw = uri.path.split("/", -1)
    return false unless raw.size == 8 && raw[0..3] == ["", "wikipedia", "commons", "thumb"]
    segments = raw.map { |segment| URI::DEFAULT_PARSER.unescape(segment) }
    return false if segments.any? { |segment| segment.match?(/[\\\/%\p{Cc}]/) || %w[. ..].include?(segment) }
    file = segments[6]
    return false unless CatalogPersonProfile.valid_filename?(file) && (!filename || filename.tr(" ", "_") == file)
    hash = Digest::MD5.hexdigest(file)
    segments[4..5] == [hash[0], hash[0, 2]] && WIDTHS.any? { |width| segments[7] == "#{width}-#{file}" }
  rescue URI::InvalidURIError, ArgumentError, EncodingError
    false
  end
end
