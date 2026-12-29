class ProfileStatistics
  Month = Data.define(:date, :films, :episodes, :listens, :listening_ms, :watching_ms)

  def initialize(profile, now: Time.current)
    @activities = profile.media_activities
    @listens = TrackListen.where(media_activity_id: @activities.select(:id)).joins(media_activity: :media_item)
    @consumption = PlaybackConsumption.where(media_activity_id: @activities.select(:id)).joins(media_activity: :media_item)
    @completions = @activities.where.not(completed_at: nil).joins(:media_item)
    @current_month = now.utc.to_date.beginning_of_month
  end

  def completed_movies = completions("movie").count
  def completed_episodes = completions("episode").count
  def started_series = completions("episode").where.not(media_items: { media_collection_id: nil }).distinct.count("media_items.media_collection_id")

  def completed_titles
    @completions.where(media_items: { kind: MediaItem::SCREEN_KINDS })
      .order(completed_at: :desc, id: :desc).limit(10).includes(media_item: :media_collection)
  end

  def top_tracks
    @listens.where(media_items: { kind: "track" })
      .group("media_items.id", "media_items.title").order(Arel.sql("COUNT(*) DESC, media_items.id ASC")).limit(10)
      .pluck("media_items.title", Arel.sql("COUNT(*)"))
  end

  def top_artists
    @listens.where(media_items: { kind: "track" }).where.not(media_items: { artist_key: nil })
      .group("media_items.artist_key").order(Arel.sql("COUNT(*) DESC, media_items.artist_key ASC")).limit(10)
      .pluck(Arel.sql("MIN(media_items.artist)"), Arel.sql("COUNT(*)"))
  end

  def listening_ms = measured("track")
  def watching_ms = measured(%w[movie episode video])

  def coverage_since
    @consumption.minimum(:created_at)
  end

  def months
    first = @current_month << 11
    range = first.beginning_of_day...@current_month.next_month.beginning_of_day
    films = monthly_counts(completions("movie"), "media_activities.completed_at", range)
    episodes = monthly_counts(completions("episode"), "media_activities.completed_at", range)
    listens = monthly_counts(@listens.where(media_items: { kind: "track" }), "track_listens.created_at", range)
    listening = monthly_measurements("track", first)
    watching = monthly_measurements(%w[movie episode video], first)
    12.times.map do |offset|
      date = first >> offset
      key = date.strftime("%Y-%m")
      Month.new(date, films[key], episodes[key], listens[key], listening[date], watching[date])
    end
  end

  private

  def completions(kind) = @completions.where(media_items: { kind: kind })

  def measured(kind)
    @consumption.where(media_items: { kind: kind }).sum(:milliseconds).nonzero?
  end

  def monthly_counts(scope, column, range)
    scope.where(column => range).group(Arel.sql("strftime('%Y-%m', #{column})")).count
  end

  def monthly_measurements(kind, first)
    @consumption.where(media_items: { kind: kind }, month: first..@current_month).group(:month).sum(:milliseconds)
  end
end
