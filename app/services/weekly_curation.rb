require "zlib"

class WeeklyCuration
  Unavailable = LocalWeeklyModel::Unavailable
  ITEM_KINDS = %w[movie episode].freeze
  COLLECTION_KINDS = %w[series].freeze
  GROUPS = {
    cinema: %w[movie],
    series: %w[series episode]
  }.freeze

  def self.model
    LocalWeeklyModel.configured_name
  end

  def initialize(profile, source, week: Date.current.beginning_of_week, model: LocalWeeklyModel.new)
    @profile = profile
    @source = source
    @week = week
    @model = model
    @items = MediaItem.in_source(source).where(kind: ITEM_KINDS)
    @collections = MediaCollection.in_source(source).where(kind: COLLECTION_KINDS)
    @random = Random.new(Zlib.crc32([profile.id, source.key, week].join("/")))
  end

  def shelves
    if @model.enabled?
      edition = @profile.weekly_editions.create_or_find_by!(source_key: @source.key, week: @week, locale: I18n.locale.to_s)
      if edition.shelves.present?
        saved = resolve(edition.shelves)
        return saved if saved.present?
      end
      edition.request_generation
    end

    GROUPS.to_a.rotate((@week.jd / 7) % GROUPS.size).filter_map do |group, kinds|
      entries = discovery(kinds, 8)
      [I18n.t("weekly.#{group}"), entries] if entries.present?
    end
  end

  def generate
    preference = Recommendations.new(@profile, @items.includes(:media_collection)).picks(limit: 10, external: false)
      .map(&:series_or_self).uniq
    pool = (preference + GROUPS.values.flat_map { |kinds| discovery(kinds, 8) }).uniq
    return [] if pool.empty? || !@model.enabled?

    contract = WeeklyShelfContract.new(pool)
    prompt = contract.prompt(week: @week, locale: I18n.locale, activity: activity)
    contract.normalize(ask_model(prompt))
  end

  private

  def discovery(kinds, limit)
    groups = kinds.filter_map do |kind|
      scope = if COLLECTION_KINDS.include?(kind)
        @collections.where(kind: kind)
      elsif ITEM_KINDS.include?(kind)
        @items.where(kind: kind, media_collection_id: nil)
      end
      next unless scope

      ids = scope.order(:id).ids.sample(limit, random: @random)
      scope.in_order_of(:id, ids).to_a if ids.present?
    end
    limit.times.flat_map { |index| groups.filter_map { |group| group[index] } }.first(limit)
  end

  def resolve(rows)
    keys = rows.flat_map { |row| row.fetch("ids") }.uniq
    media_ids = keys.grep(/\Am\d+\z/).map { |key| key.delete_prefix("m").to_i }
    collection_ids = keys.grep(/\Ac\d+\z/).map { |key| key.delete_prefix("c").to_i }
    media = MediaItem.where(source_key: @source.key, id: media_ids)
    collections = MediaCollection.where(source_key: @source.key, id: collection_ids)
    allowed_kinds = ITEM_KINDS + COLLECTION_KINDS
    included, excluded = (media + collections).partition { |entry| allowed_kinds.include?(entry.kind) }
    entries = included.select(&:available?).index_by { |entry| WeeklyShelfContract.entry_key(entry) }
    excluded_keys = excluded.map { |entry| WeeklyShelfContract.entry_key(entry) }.to_set
    rows.filter_map do |row|
      ids = row.fetch("ids")
      next if ids.any? { |id| excluded_keys.include?(id) }

      resolved = entries.values_at(*ids).compact
      [row.fetch("title"), resolved] if resolved.present?
    end
  end

  def activity
    @profile.media_activities.where(media_item_id: @items.select(:id))
      .where("completed_at IS NOT NULL OR favorite = ? OR rating IS NOT NULL", true)
      .includes(:media_item).order(updated_at: :desc).limit(8).map do |event|
        { title: event.media_item.title, kind: event.media_item.kind, favorite: event.favorite, rating: event.rating }
      end
  end

  def ask_model(prompt)
    @model.generate(prompt: prompt, schema: WeeklyShelfContract.schema, seed: @week.jd)
  end
end
