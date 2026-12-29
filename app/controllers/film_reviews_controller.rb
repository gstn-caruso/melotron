require "digest"

class FilmReviewsController < ApplicationController
  before_action :load_film
  helper_method :letterboxd_frame_id

  rescue_from LetterboxdApi::Error do |error|
    if @cursor
      @entries_error = error.message
      render :entries, layout: false, status: :bad_gateway
    else
      redirect_to review_path, status: :see_other, alert: error.message
    end
  end

  def save
    unless finished?
      return redirect_to(media_item_path(@item, **(@saga_navigation&.item_params || {})), status: :see_other, alert: I18n.t("messages.review_watch_first"))
    end

    fields = params.expect(review: [:rating, :body, :spoilers])
    rating = Float(fields[:rating], exception: false) if fields[:rating].present?
    if fields[:rating].present? && !MediaActivity::RATINGS.include?(rating)
      return redirect_to(review_path, status: :see_other, alert: I18n.t("messages.review_rating_invalid"))
    end
    if @entry.update(rating: rating, review: fields[:body].to_s.strip.presence, review_spoilers: fields[:spoilers] == "1")
      redirect_to review_path, status: :see_other, notice: I18n.t("messages.review_saved")
    else
      redirect_to review_path, status: :see_other, alert: I18n.t("messages.review_too_long")
    end
  end

  def show
    cursor = params[:cursor].to_s.first(512).presence
    if cursor && turbo_frame_request_id == letterboxd_frame_id(cursor)
      @cursor = cursor
      load_entries
      return render :entries, layout: false
    end

    @film = api.film_for(@item)
    @film_url = LetterboxdItems.official_url(@film["link"])
    @average = FilmSource.letterboxd_rating(@film["rating"]) || letterboxd_average
    if @average && @film_url
      FilmSource.upsert({
        media_item_id: @item.id, media_identity: @item.imdb_identity, provider: "letterboxd", origin: "letterboxd",
        url: @film_url, rating: @average, rating_date: Date.current
      }, unique_by: [:media_item_id, :provider, :origin])
    end
    load_entries
  end

  def publish
    unless finished?
      return redirect_to(media_item_path(@item, **(@saga_navigation&.item_params || {})), status: :see_other, alert: I18n.t("messages.review_watch_before_publishing"))
    end

    @entry.with_lock { api.publish(@item, @entry) }
    redirect_to review_path, status: :see_other, notice: I18n.t("messages.review_sent")
  end

  private

  def load_film
    @item = items.where(kind: "movie").find(params[:id])
    @entry = current_profile.media_activities.find_by(media_item: @item)
    @saga_navigation = SagaNavigation.for_item(@item, params)
  end

  def load_entries
    @review_id = params[:resena].to_s.presence
    result = if @review_id
      api.comments(@review_id, cursor: @cursor)
    else
      film = @film || api.film_for(@item)
      api.reviews(film["id"], cursor: @cursor)
    end
    @entries = Array(result["items"])
    @next_cursor = result["next"].to_s.first(512).presence
    @next_cursor = nil if @next_cursor == @cursor
  end

  def letterboxd_frame_id(cursor)
    "letterboxd-entries-#{Digest::SHA256.hexdigest(cursor)}"
  end

  def letterboxd_average
    FilmSource.letterboxd_rating(api.statistics(@film["id"])["rating"])
  rescue LetterboxdApi::Error
    # Some API clients can read reviews but do not have access to ratings.
    nil
  end

  def finished?
    @entry && (@entry.completed? || @entry.completed_at.present?)
  end

  def review_path
    media_item_path(@item, **(@saga_navigation&.item_params || {}), anchor: "resena")
  end

  def api
    @api ||= LetterboxdApi.new(current_profile)
  end
end
