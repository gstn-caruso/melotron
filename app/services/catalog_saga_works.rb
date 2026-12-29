# A grouping is a saga only when the visible inventory contains at least two
# independently identifiable works. Episodes and ancillary files are not
# themselves franchises; their recorded membership remains intact.
class CatalogSagaWorks
  def self.from_members(members)
    new(members.select(&:visible?).map do |member|
      [member.entry, member.role, member.decision == "included" && member.evidence == "manual"]
    end)
  end

  def initialize(candidates)
    @candidates = candidates
    @explicit = candidates.filter_map { |entry, _role, explicit| entry if explicit }.to_set
  end

  def entries
    @entries ||= begin
      potential = @candidates.select do |entry, role, _explicit|
        entry && (role.in?(%w[series movie]) && entry.kind == role || (role == "ova" && entry.kind == "movie" && entry.media_collection_id.nil?))
      end
      potential.map(&:first).uniq.group_by(&:class).each do |model, records|
        ActiveRecord::Associations::Preloader.new(records: records, associations: model.catalog_metadata_identity_associations).call
      end
      potential.filter_map do |entry, role, explicit|
        if role.in?(%w[series movie]) || explicit || self.class.verified_identity?(entry)
          entry
        end
      end.uniq
    end
  end

  def self.verified_identity?(entry)
    imdb_id = entry.catalog_imdb_id
    ImdbItems::ID.match?(imdb_id.to_s) &&
      [entry.official_imdb_match&.imdb_id, entry.manually_confirmed_imdb_id].include?(imdb_id)
  end

  def qualified?
    entries.combination(2).any? do |left, right|
      next true unless self.class.possibly_same_work?(left, right)

      # An explicit human grouping may resolve ambiguous local labels, but
      # cannot manufacture a second work from the same known IMDb identity.
      left_id, right_id = left.catalog_imdb_id, right.catalog_imdb_id
      (@explicit.include?(left) || @explicit.include?(right)) && !(left_id.present? && left_id == right_id)
    end
  end

  # Duplicate encodes with the same resolved identity, or ambiguous matching
  # titles and compatible years, are not evidence for two independent works.
  def self.possibly_same_work?(left, right)
    return true if left == right

    left_id = left.catalog_imdb_id
    right_id = right.catalog_imdb_id
    if left_id.present? && right_id.present?
      return true if left_id == right_id
      return false if verified_identity?(left) && verified_identity?(right)
    end
    return false unless left.kind == right.kind

    left_titles = [left.title, left.original_title].compact.map { |title| MediaText.normalize(title) }.reject(&:blank?)
    right_titles = [right.title, right.original_title].compact.map { |title| MediaText.normalize(title) }.reject(&:blank?)
    (left_titles & right_titles).any? && (left.year.nil? || right.year.nil? || left.year == right.year)
  end
end
