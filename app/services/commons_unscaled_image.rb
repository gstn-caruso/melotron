require "digest/md5"
require "uri"

# A bounded original offered as an unscaled thumbnail by the Commons API.
# It is a separate capability from ordinary thumbnail URLs: size evidence is
# mandatory and travels through the budget and decoder transport boundary.
class CommonsUnscaledImage < Data.define(:url, :filename, :mime, :size, :width, :height)
  TRACKERS = %w[utm_source=commons.wikimedia.org utm_campaign=imageinfo utm_content=thumbnail_unscaled].sort.freeze

  def self.from_imageinfo(info, filename:)
    return unless info.is_a?(Hash) && info["thumburl"].is_a?(String)
    uri = URI.parse(info["thumburl"])
    if uri.query
      return unless uri.query.split("&", -1).sort == TRACKERS

      uri.query = nil
    end
    image = new(url: uri.to_s.freeze, filename: filename.to_s.dup.freeze, mime: info["mime"].to_s.dup.freeze,
      size: info["size"], width: info["width"], height: info["height"])
    image if image.valid?
  rescue URI::InvalidURIError, ArgumentError, EncodingError
    nil
  end

  def valid?
    return false unless url.is_a?(String) && CatalogPersonProfile.valid_filename?(filename) &&
      %w[image/jpeg image/png].include?(mime) && size.is_a?(Integer) && size.between?(12, CatalogPersonProfile::MAX_BYTES) &&
      width.is_a?(Integer) && height.is_a?(Integer) &&
      width.between?(1, CatalogPersonPortrait::MAX_INPUT_DIMENSION) && height.between?(1, CatalogPersonPortrait::MAX_INPUT_DIMENSION) &&
      width * height <= CatalogPersonPortrait::MAX_PIXELS
    uri = URI.parse(url)
    return false unless uri.is_a?(URI::HTTPS) && uri.host == "upload.wikimedia.org" && uri.port == 443 &&
      uri.userinfo.nil? && uri.query.nil? && uri.fragment.nil?
    raw = uri.path.split("/", -1)
    return false unless raw.size == 6 && raw[0..2] == ["", "wikipedia", "commons"]
    segments = raw.map { |segment| URI::DEFAULT_PARSER.unescape(segment) }
    return false if segments.any? { |segment| segment.match?(/[\\\/%\p{Cc}]/) || %w[. ..].include?(segment) }
    file = segments[5]
    return false unless file == filename.tr(" ", "_") && CatalogPersonProfile.valid_filename?(file)
    hash = Digest::MD5.hexdigest(file)
    segments[3..4] == [hash[0], hash[0, 2]]
  rescue URI::InvalidURIError, ArgumentError, EncodingError
    false
  end
end
