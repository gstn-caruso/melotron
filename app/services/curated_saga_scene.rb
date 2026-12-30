require "fileutils"
require "tempfile"

# Explicit editorial choice, independent of Sol publication. Tokens are
# fixed trusted artwork, never arbitrary CSS/URLs or inferred settings.
class CuratedSagaScene
  TEMPLATES = %w[digital_network].freeze
  MAX_ROWS = 10

  def initialize(saga)
    @saga = saga
  end

  def identity
    CatalogWorkDesignInput.new(@saga, locale: :es).identity_digest
  end

  def self.style_for(saga, poster_entry)
    return unless CachedPosterPalette.enabled? && saga && poster_entry

    scene = new(saga).read
    palette = CachedPosterPalette.new(poster_entry).palette if scene
    CatalogBackgroundStyle.new(scene, palette) if scene && palette
  end

  def read
    data = JSON.parse(File.binread(path, 1024))
    data["template"] if current?(data)
  rescue JSON::ParserError, SystemCallError, IOError
    nil
  end

  def write(data)
    raise ArgumentError, "Escena curada inválida" unless current?(data)

    FileUtils.mkdir_p(path.dirname)
    Tempfile.create(["scene-", ".json"], path.dirname) do |file|
      file.write(JSON.generate(data))
      file.flush
      File.rename(file.path, path)
    end
    true
  end

  def current?(data)
    data.is_a?(Hash) && data.keys.sort == %w[identity saga_id source source_key template] &&
      data["source"] == "editorial_review" && data["source_key"] == @saga.source_key &&
      data["saga_id"] == @saga.id && TEMPLATES.include?(data["template"]) &&
      @saga.qualified? && data["identity"] == identity
  end

  private

  def path = Rails.root.join("storage", "saga-scenes", @saga.source_key, "#{@saga.id}.json")
end
