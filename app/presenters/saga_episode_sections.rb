# Persisted saga membership is already authoritative. Group only the episodic
# works and share the exact same rows/labels as the series detail.
class SagaEpisodeSections
  Section = Data.define(:key, :title, :cards)
  ROLES = %w[episode ova extra].freeze

  attr_reader :sections, :selected

  def initialize(members:, progress:, requested:)
    series = members.select { |member| member.role == "series" }.map(&:entry).index_by(&:id)
    episodic = members.select { |member| ROLES.include?(member.role) }
    episode_entries = episodic.select { |member| member.role == "episode" }.map(&:entry)
    verified = series.values.flat_map do |collection|
      ImdbEpisodeRatings.new(collection, episode_entries.select { |entry| entry.media_collection_id == collection.id })
        .seasons.flat_map(&:episodes).select(&:imdb_id)
    end.index_by { |episode| episode.entry.id }

    cards = episodic.map do |member|
      [member.role, SeriesEpisodes::Episode.new(member.entry, progress[member.entry.id], verified[member.entry.id])]
    end
    groups = cards.group_by do |role, card|
      role == "episode" ? [card.entry.media_collection_id, card.season_key] : [nil, role]
    end
    groups = groups.sort_by do |(collection_id, key), _|
      [SeriesEpisodes::EXTRA_ROLES.include?(key) ? 1 : 0, collection_id || 0,
       key == SeriesEpisodes::UNKNOWN ? Float::INFINITY : key.to_i, SeriesEpisodes::EXTRA_ROLES.index(key) || 0]
    end
    @sections = groups.map do |(collection_id, key), rows|
      label = SeriesEpisodes.section_label(key)
      label = "#{series[collection_id].display_title} · #{label}" if series.size > 1 && series.key?(collection_id)
      cards = rows.map(&:last)
      cards = cards.sort_by { |card| [card.number || Float::INFINITY, card.entry.id] } unless SeriesEpisodes::EXTRA_ROLES.include?(key)
      section_key = SeriesEpisodes::EXTRA_ROLES.include?(key) ? key : "series-#{collection_id || 'unassigned'}-season-#{key}"
      Section.new(section_key, label, cards)
    end
    @selected = @sections.find { |section| section.key == requested } || default
  end

  def self.play_entry(cards)
    cards.select(&:continuing?).max_by { |card| card.activity.played_at || Time.at(0) } ||
      cards.find { |card| !card.watched? } || cards.first
  end

  private

  def default
    continuing = @sections.flat_map do |section|
      section.cards.select(&:continuing?).map { |card| [section, card.activity.played_at || Time.at(0)] }
    end.max_by(&:last)
    continuing&.first || @sections.find { |section| section.key.match?(/-season-[1-9]\d*\z/) && section.cards.any? { |card| !card.watched? } } ||
      @sections.find { |section| section.key.match?(/-season-[1-9]\d*\z/) } || @sections.first
  end
end
