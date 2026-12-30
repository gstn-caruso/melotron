# A saga is a hub of independent works plus optional bonus material.
# Only an explicitly declared distributed collection condenses its OVA/OAD
# chapters into one card; an incidental parent association proves nothing.
class CatalogSagaDetail
  attr_reader :series, :movies, :ova_series, :ovas, :extras, :works

  def initialize(saga, members)
    grouped = members.group_by(&:role)
    @ova_series, @series = grouped.fetch("series", []).partition { |member| member.entry.distribution.present? }
    @movies = grouped.fetch("movie", [])
    @works = saga.independent_works(members)
    all_series_ids = (@series + @ova_series).map(&:media_collection_id)
    distributed_ids = @ova_series.map(&:media_collection_id)
    supplementary = %w[ova extra episode].flat_map { |role| grouped.fetch(role, []) }.reject do |member|
      parent_id = member.media_item.media_collection_id
      (member.role == "episode" && all_series_ids.include?(parent_id)) ||
        (member.role == "ova" && distributed_ids.include?(parent_id))
    end
    @ovas, @extras = supplementary.partition { |member| member.role == "ova" }
  end

  def shown_members = series + movies + ova_series + ovas + extras

  def counts
    { "series" => series.size, "movie" => movies.size, "ova" => ova_series.size + ovas.count { |member| works.include?(member.entry) },
      "extra" => extras.size }.reject { |_, count| count.zero? }
  end
end
