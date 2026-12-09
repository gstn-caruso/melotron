require "csv"

module ImdbItems
  ID = /\Att\d{7,12}\z/

  def self.id_from(value)
    value.to_s[/\btt\d{7,12}\b/i]&.downcase
  end

  def self.community_rating(value)
    score = Float(value, exception: false)
    score if score && (1.0..10.0).cover?(score)
  end

  def self.import(upload)
    unless upload.respond_to?(:original_filename)
      raise ProfileSources::Error, I18n.t("messages.imdb_choose_csv")
    end
    raise ProfileSources::Error, I18n.t("messages.csv_too_large") if upload.size > 5.megabytes

    csv = CSV.parse(upload.read.force_encoding(Encoding::UTF_8).scrub.delete_prefix("\uFEFF"), headers: true)
    headers = csv.headers.compact.index_by { |header| header.strip.downcase }
    unless %w[const title year].all? { |column| headers.key?(column) }
      raise ProfileSources::Error, I18n.t("messages.imdb_csv_columns")
    end

    csv.each_with_object({}) do |row, entries|
      imdb_id = row[headers["const"]].to_s.strip
      title = row[headers["title"]].to_s.strip
      next unless ID.match?(imdb_id) && title.present?

      entries[imdb_id] = {
        "title" => title, "original_title" => row[headers["original title"]],
        "year" => row[headers["year"]].to_i,
        "rating" => community_rating(row[headers["your rating"] || headers["you rated"]]),
        "community_rating" => community_rating(row[headers["imdb rating"]])
      }.compact
    end
  rescue CSV::MalformedCSVError
    raise ProfileSources::Error, "No se pudo leer el CSV de IMDb."
  end

  def self.index(entries)
    entries.each_with_object({}) do |(id, entry), index|
      [entry["title"], entry["original_title"]].compact.each do |name|
        key = [MediaText.normalize(name), entry["year"]]
        index[key] ||= []
        index[key] << id unless index[key].include?(id)
      end
    end
  end

  def self.match(item, entries, index = nil, imdb_id: nil)
    imdb_id ||= item.imdb_id || id_from(item.relative_path)
    return entries[imdb_id]&.merge("id" => imdb_id) if imdb_id
    return unless item.year

    index ||= index(entries)
    matches = [item.title, item.original_title].compact.flat_map do |name|
      index.fetch([MediaText.normalize(name), item.year], [])
    end.uniq
    return unless matches.one?

    entries.fetch(matches.first).merge("id" => matches.first)
  end
end
