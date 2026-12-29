# Persisted saga membership is already authoritative. Group only the episodic
# works and share the exact same rows/labels as the series detail.
class SagaEpisodeSections
  Section = Data.define(:key, :title, :cards)
  ROLES = ["episode", *SeriesEpisodes::EXTRA_ROLES].freeze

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
      Section.new(self.class.section_key(collection_id, key), label, cards)
    end
    @selected = @sections.find { |section| section.key == requested } || default
  end

  def self.section_key(collection_id, key)
    SeriesEpisodes::EXTRA_ROLES.include?(key) ? key : "series-#{collection_id || 'unassigned'}-season-#{key}"
  end

  def self.valid_key?(key)
    key.is_a?(String) && (SeriesEpisodes::EXTRA_ROLES.include?(key) ||
      key.match?(/\Aseries-(?:[1-9]\d*|unassigned)-season-(?:\d{1,5}|unknown)\z/))
  end

  def self.series_section(key, series_id)
    return key if SeriesEpisodes::EXTRA_ROLES.include?(key)

    prefix = section_key(series_id, "")
    key.delete_prefix(prefix) if key&.start_with?(prefix)
  end

  def self.member_key(member)
    case member.role
    when *SeriesEpisodes::EXTRA_ROLES
      section_key(nil, member.role)
    when "episode"
      entry = member.entry
      return section_key(entry.media_collection_id, entry.season.to_s) if entry.season

      # Without local numbering, locate the member in the actual verified
      # groups; do not establish a position from its title or a single match.
      yield.key_for(entry)
    end
  end

  def key_for(entry)
    sections.find { |section| section.cards.any? { |card| card.entry.id == entry.id } }&.key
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
