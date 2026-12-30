class CatalogMetadataCoverage
  PROVIDERS = %w[nfo embedded imdb cinemeta wikidata wikipedia musicbrainz public_identity manual].freeze

  def initialize(source = MediaSource.new)
    @source = source
  end

  def report
    @source.configured? ? collect : {}
  end

  def print_to(output)
    report.each do |kind, data|
      output.puts "#{kind}: #{data.fetch(:total)} disponibles"
      data.fetch(:fields).each do |field, counts|
        output.puts "  #{field}: #{counts.fetch(:covered)} cubiertos, #{counts.fetch(:missing)} faltantes"
      end
      output.puts "  Fuentes: " + data.fetch(:sources).map { |name, count| "#{name}=#{count}" }.join(", ")
    end
  end

  private

  def collect
    report = {}
    items = MediaItem.in_source(@source).includes(:file_metadata, :imdb_title_match, :imdb_match_decisions, media_collection: :imdb_match_decisions)
    collections = MediaCollection.in_source(@source).includes(:imdb_title_match, :imdb_match_decisions)
    [items, collections].each do |scope|
      scope.find_each do |entry|
        evidence = Evidence.new(entry)
        stats = report[entry.kind] ||= empty_counts(evidence.fields.keys)
        stats[:total] += 1
        evidence.fields.each { |field, covered| stats[:fields][field][covered ? :covered : :missing] += 1 }
        evidence.providers.each { |provider| stats[:sources][provider] += 1 }
      end
    end
    report.sort.to_h
  end

  def empty_counts(fields)
    { total: 0, fields: fields.index_with { { covered: 0, missing: 0 } }, sources: PROVIDERS.index_with(0) }
  end

  class Evidence
    def initialize(entry)
      @entry = entry
      @imported = entry.imported_metadata
    end

    def fields
      result = {
        title: @entry.display_title.present? || supplied?("primary_title"),
        original_title: @entry.original_title.present? || supplied?("original_title"),
        year: positive?(@entry.display_year) || supplied?("start_year") { |year| positive?(year) },
        synopsis: synopsis?,
        genres: @entry.catalog_genres.any?,
        file_duration: current_duration?,
        provider_runtime: supplied?("runtime_minutes") { |duration| positive?(duration) },
        credits: @entry.catalog_details.fetch(:credits).values.any?(&:present?)
      }
      result.except! :original_title, :synopsis if @entry.kind == "track"
      result.except! :file_duration unless @entry.is_a?(MediaItem)
      result.except! :provider_runtime if @entry.kind.in?(%w[album video])
      result
    end

    def providers
      found = @imported.filter_map do |provider, data|
        provider if PROVIDERS.include?(provider) && meaningful?(data.except("checked_at", "input_id", "match_identity"))
      end
      found << "nfo" if meaningful?(@entry.nfo_metadata)
      found << "wikipedia" if wikipedia?
      found << "imdb" if @entry.official_imdb_match
      found << "manual" if @entry.manual_fields.any?
      found.uniq
    end

    private

    def supplied?(field)
      @imported.values.any? do |data|
        value = data[field]
        block_given? ? yield(value) : value.present?
      end
    end

    def synopsis?
      return @entry.display_synopsis.present? if @entry.manual_metadata.key?("synopsis")

      @entry.description.present? || (@entry.is_a?(MediaItem) && @entry.localized_descriptions.values.any?(&:present?)) || wikipedia?
    end

    def wikipedia?
      return true if @entry.catalog_wikipedia_synopsis.present?

      @entry.is_a?(MediaItem) && @entry.wikipedia_synopsis_current? &&
        @entry.wikipedia_synopses.fetch("translations", {}).values.any? { |data| data["text"].present? }
    end

    def current_duration?
      return false unless @entry.is_a?(MediaItem)

      metadata = @entry.file_metadata
      metadata&.current_for?(@entry) && positive?(metadata.data.dig("format", "duration"))
    end

    def positive?(value)
      number = Float(value, exception: false)
      number && number.finite? && number.positive?
    end

    def meaningful?(data)
      case data
      when Hash then data.values.any? { |value| meaningful?(value) }
      when Array then data.any? { |value| meaningful?(value) }
      else data.present?
      end
    end
  end
end
