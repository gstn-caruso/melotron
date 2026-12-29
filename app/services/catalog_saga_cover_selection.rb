# Choose the identifying work by persisted titles and existing editorial/manual
# decisions. Rendering may use an alternative with artwork; an import can
# target the identifying work even when it does not yet have a cover.
class CatalogSagaCoverSelection
  def initialize(saga, entries)
    @saga, @entries = saga, entries
    @artwork = {}
    @works = entries.select { |member| %w[series movie].include?(member.role) }
  end

  def cover_member
    candidates.find { |member| artwork?(member) } || candidates.first
  end

  def representative_member
    return manual if manual

    identifying = named_works
    return identifying.find { |member| artwork?(member) } || identifying.first if identifying.any?

    primary = primary_works
    primary.find { |member| artwork?(member) } || primary.first
  end

  private

  def candidates
    [manual, *named_works, *primary_works, *@entries].compact.uniq
  end

  def primary_works
    series, films = @works.partition { |member| member.role == "series" }
    [editorial, *series, *films].compact.uniq
  end

  def manual = @entries.find { |member| member.reference == @saga.manual_cover_reference }
  def editorial = @works.find { |member| member.reference == @saga.cover_reference }

  def named_works
    @named_works ||= begin
      name = normalized(@saga.display_title)
      if name.blank?
        []
      else
        @works.each_with_index.filter_map do |member, index|
          titles = [normalized(member.entry.display_title), normalized(member.entry.original_title)]
          rank = if titles.first == name
            0
          elsif titles.last == name
            1
          elsif titles.any? { |title| title.present? && without_article(title) == without_article(name) }
            2
          end
          [rank, index, member] if rank
        end.sort_by { |rank, index, _| [rank, index] }.map(&:last)
      end
    end
  end

  def artwork?(member)
    @artwork.fetch(member) { @artwork[member] = CatalogSagaArtwork.new(member.entry).route_params.present? }
  end

  def normalized(value)
    value.to_s.unicode_normalize(:nfkc).downcase.gsub(/[^\p{L}\p{N}]+/, " ").strip
  end

  def without_article(title) = title.sub(/\Athe /, "")
end
