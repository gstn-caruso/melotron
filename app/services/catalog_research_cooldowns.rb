require "tempfile"
require "fileutils"

# Read/write the same provider cooldown checkpoint as conventional metadata.
# The caller owns CatalogProviderLookupLock while reading and amending it.
class CatalogResearchCooldowns
  def initialize(source, path: Rails.root.join("storage", "catalog-enrichment-#{source.key}.json"))
    @path = Pathname.new(path)
  end

  def permits?(seed, now:)
    groups = seed.kind == "artist" ? %w[musicbrainz] : %w[wikidata wikipedia]
    permits_groups?(groups, now: now)
  end

  def permits_groups?(groups, now:)
    data = read
    groups.none? { |group| data[group].is_a?(Integer) && data[group] > now.to_i }
  end

  def remember(error, now: Time.current)
    # ListenBrainz has no conventional metadata consumer; the failed dossier
    # blocks subsequent research while its uncertain turn is inspected.
    return unless %w[wikidata wikipedia musicbrainz].include?(error.group)
    data = read
    data[error.group] = [data[error.group].to_i, now.to_i + error.seconds].max
    FileUtils.mkdir_p(@path.dirname)
    Tempfile.create("catalog-enrichment", @path.dirname) do |file|
      file.write(data.to_json)
      file.flush
      File.rename(file.path, @path)
    end
  end

  private

  def read
    data = JSON.parse(File.read(@path)) if @path.file? && @path.size < 4096
    data.is_a?(Hash) ? data : {}
  rescue JSON::ParserError, Errno::ENOENT
    {}
  end
end
