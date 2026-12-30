# Movie-only reading order and a palette from effective catalogue metadata.
# No file probes, network lookups or generated styles happen in the view.
class MovieDetailPresentation
  def initialize(item, details:, imdb_metadata:)
    @item = item
    @details = details || { credits: {}, genres: [], tags: [], sources: {} }
    @imdb_metadata = imdb_metadata || {}
  end

  def genres = @details.fetch(:genres)
  def directors = @details.fetch(:credits).fetch("director", [])

  def theme
    (GenreVocabulary.editorial_keys(genres).first || :neutral).to_s.tr("_", "-")
  end

  def background_style
    return @background_style if defined?(@background_style)

    @background_style = CatalogWorkDesign.background_style_for(@item)
  end

  def metadata
    [@item.display_year, duration_label(runtime_minutes), *genres].compact.join(" · ")
  end

  def imdb_facts
    {
      "original_title" => @imdb_metadata["original_title"].presence,
      "release_years" => @imdb_metadata["start_year"],
      "runtime" => duration_label(runtime_minutes),
      "genres" => Array(@imdb_metadata["genres"]).join(" · ").presence
    }.compact
  end

  def file_facts
    streams = Array(cached_file_data["streams"]).grep(Hash)
    video = streams.select { |stream| stream["codec_type"] == "video" && stream.dig("disposition", "attached_pic") != 1 }
    audio = streams.select { |stream| stream["codec_type"] == "audio" }
    video_details = stream_details(video) { |stream| resolution(stream) }
    audio_details = stream_details(audio) do |stream|
      channels = positive_integer(stream["channels"])
      I18n.t("screen_details.channels", count: channels) if channels
    end
    {
      "format" => @item.extension.delete_prefix(".").upcase.presence,
      "video" => video_details,
      "audio" => audio_details
    }.compact
  end

  def lower_details
    seen = genres.map { |genre| MediaText.normalize(genre) }
    @details.merge(credits: @details.fetch(:credits).except("director"), genres: [],
      sources: @details.fetch(:sources).slice("wikidata", "wikipedia", "cinemeta_public"),
      tags: @details.fetch(:tags).reject { |tag| seen.include?(MediaText.normalize(tag)) })
  end

  private

  def cached_file_data
    @cached_file_data ||= begin
      saved = @item.file_metadata
      saved&.current_for?(@item) && saved.data.is_a?(Hash) ? saved.data : {}
    end
  end

  def codec(stream)
    name = stream["codec_name"]
    name.upcase if name.is_a?(String) && name.match?(/\A[a-z0-9_]+\z/i) && !name.casecmp?("unknown")
  end

  def stream_details(streams)
    streams.filter_map do |stream|
      [codec(stream), yield(stream), bitrate(stream["bit_rate"])].compact.join(" · ").presence
    end.uniq.join(" / ").presence
  end

  def resolution(stream)
    width = positive_integer(stream["width"])
    height = positive_integer(stream["height"])
    return unless width && height

    label = { [3840, 2160] => "4K UHD", [4096, 2160] => "4K DCI", [1920, 1080] => "Full HD", [1280, 720] => "HD" }[[width, height]]
    return "#{width} × #{height}" unless label
    return label unless height.in?([1080, 720])

    scan = case stream["field_order"]
    when "progressive" then "p"
    when "tt", "bb", "tb", "bt" then "i"
    end
    scan ? "#{label} (#{height}#{scan})" : label
  end

  def bitrate(value)
    return unless value.to_s.match?(/\A[0-9]+\z/) && value.to_i.positive?

    rate = value.to_i
    divisor, unit = rate >= 1_000_000 ? [1_000_000, "Mb/s"] : [1_000, "kb/s"]
    amount = ActiveSupport::NumberHelper.number_to_rounded(rate.fdiv(divisor), precision: 2, strip_insignificant_zeros: true)
    "#{amount} #{unit}"
  end

  def positive_integer(value)
    value if value.is_a?(Integer) && value.positive?
  end

  def duration_label(minutes)
    return unless minutes

    hours, remainder = minutes.divmod(60)
    parts = []
    parts << I18n.t("screen_details.duration_hours", count: hours) if hours.positive?
    parts << I18n.t("screen_details.duration_minutes", count: remainder) if remainder.positive?
    parts.join(" ")
  end

  def runtime_minutes
    return @runtime_minutes if defined?(@runtime_minutes)

    minutes = @imdb_metadata["runtime_minutes"]
    @runtime_minutes = if minutes.is_a?(Integer) && minutes.positive?
      minutes
    else
      seconds = Float(cached_file_data.dig("format", "duration"), exception: false)
      [(seconds / 60).round, 1].max if seconds&.finite? && seconds.positive?
    end
  end
end
