require "csv"

class LetterboxdCsvReader
  IMPORT_TYPES = %w[ratings watched watchlist diary reviews comments].freeze
  Import = Data.define(:type, :entries, :origin, :records) do
    def count
      (entries || records).size
    end
  end

  def read(upload)
    raise ProfileSourceError, I18n.t("messages.letterboxd_choose_csv") unless upload.respond_to?(:original_filename)
    raise ProfileSourceError, I18n.t("messages.csv_too_large") if upload.size > 5.megabytes

    type = File.basename(upload.original_filename.downcase, ".csv")
    raise ProfileSourceError, I18n.t("messages.letterboxd_csv_kind") unless IMPORT_TYPES.include?(type)

    csv = CSV.parse(upload.read.force_encoding(Encoding::UTF_8).scrub.delete_prefix("\uFEFF"), headers: true)
    if type == "comments"
      return Import.new(type: type, entries: nil, origin: "comments_csv", records: LetterboxdItems.from_csv(csv, "comment"))
    end

    raise ProfileSourceError, I18n.t("messages.letterboxd_csv_columns") unless %w[Name Year].all? { |header| csv.headers.include?(header) }

    entries = csv.filter_map do |row|
      next if row["Name"].blank?

      LetterboxdItems.profile_entry(row["Name"], row["Year"], row["Rating"])
    end
    if type == "reviews"
      Import.new(type: type, entries: entries, origin: "reviews_csv", records: LetterboxdItems.from_csv(csv, "review"))
    else
      Import.new(type: type, entries: entries, origin: nil, records: [])
    end
  rescue CSV::MalformedCSVError
    raise ProfileSourceError, I18n.t("messages.bad_csv")
  end
end
