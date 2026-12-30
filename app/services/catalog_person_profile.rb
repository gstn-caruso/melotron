require "digest"
require "fileutils"
require "tempfile"
require "uri"

# A shared public biography, cached by exact Wikidata person identity.
# Reading the profile never talks to a provider or inspects library files.
class CatalogPersonProfile
  MAX_BYTES = 2.megabytes
  LICENSES = {
    "CC BY 4.0" => "https://creativecommons.org/licenses/by/4.0/",
    "CC BY-SA 4.0" => "https://creativecommons.org/licenses/by-sa/4.0/",
    "CC BY 3.0" => "https://creativecommons.org/licenses/by/3.0/",
    "CC BY-SA 3.0" => "https://creativecommons.org/licenses/by-sa/3.0/",
    "CC0" => "https://creativecommons.org/publicdomain/zero/1.0/",
    "Public domain" => "https://creativecommons.org/publicdomain/mark/1.0/"
  }.freeze

  def initialize(identity, root: Rails.root.join("storage", "person-profiles"))
    @identity = identity
    @root = root
  end

  def details
    return {} unless directory
    file = directory.join("profile.json")
    return {} unless file.file? && file.size <= 16.kilobytes
    data = JSON.parse(file.read)
    data.is_a?(Hash) && data["qid"] == @identity.id ? data : {}
  rescue SystemCallError, JSON::ParserError
    {}
  end

  def description(data = details, locale: I18n.locale.to_s)
    data.dig("descriptions", locale) || data.dig("descriptions", "en")
  end

  def citizenships(data = details, locale: I18n.locale.to_s)
    Array(data.dig("citizenships", locale).presence || data.dig("citizenships", "en")).filter_map { |country| country["name"] }
  end

  def evidence_url
    "https://www.wikidata.org/wiki/#{@identity.id}" if directory
  end

  def source_url(photo)
    "https://commons.wikimedia.org/wiki/File:#{URI.encode_www_form_component(photo.fetch('file').tr(' ', '_'))}"
  end

  def fresh?(at: Time.current)
    details["checked_at"].to_i > (at - 90.days).to_i
  end

  def portrait(data = details)
    photo = data["portrait"]
    return unless directory && photo.is_a?(Hash) && LICENSES.key?(photo["license"]) && photo["digest"].to_s.match?(/\A[0-9a-f]{64}\z/) &&
      photo["author"].is_a?(String) && photo["author"].present? && photo["file"].is_a?(String) && photo["file"].present?
    path = directory.join("#{photo['digest']}.webp")
    photo if path.file? && path.size.between?(12, MAX_BYTES)
  end

  def portrait_path
    photo = portrait
    directory.join("#{photo['digest']}.webp") if photo
  end

  def store(data, image: nil, at: Time.current)
    return false unless directory
    FileUtils.mkdir_p(directory)
    stored = data.merge("qid" => @identity.id, "checked_at" => at.to_i)
    if image
      digest = Digest::SHA256.hexdigest(image)
      atomic_write(directory.join("#{digest}.webp"), image)
      stored["portrait"] = stored.fetch("portrait").merge("digest" => digest)
    else
      stored.delete("portrait")
    end
    atomic_write(directory.join("profile.json"), stored.to_json)
    true
  end

  private

  def directory
    @root.join(@identity.id) if @identity&.provider == "wikidata" && ScreenPersonIdentity.parse(@identity.attributes) == @identity
  end

  def atomic_write(path, bytes)
    Tempfile.create("person-", path.dirname) do |file|
      file.binmode
      file.write(bytes)
      file.flush
      File.rename(file.path, path)
    end
  end
end
