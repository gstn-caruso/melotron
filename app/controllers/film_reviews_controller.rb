class FilmReviewsController < ApplicationController
  before_action :load_film

  rescue_from LetterboxdApi::Error do |error|
    redirect_to media_item_path(@item, anchor: "resena"), status: :see_other, alert: error.message
  end

  def save
    unless finished?
      return redirect_to(media_item_path(@item), status: :see_other, alert: I18n.t("messages.review_watch_first"))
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
    @film = api.film_for(@item)
    @film_url = LetterboxdItems.official_url(@film["link"])
    @average = FilmSource.letterboxd_rating(@film["rating"]) || letterboxd_average
    if @average && @film_url
      FilmSource.upsert({
        media_item_id: @item.id, media_identity: @item.imdb_identity, provider: "letterboxd", origin: "letterboxd",
        url: @film_url, rating: @average, rating_date: Date.current
      }, unique_by: [:media_item_id, :provider, :origin])
    end
    load_reviews
  end

  def publish
    unless finished?
      return redirect_to(media_item_path(@item), status: :see_other, alert: I18n.t("messages.review_watch_before_publishing"))
    end

    @entry.with_lock { api.publish(@item, @entry) }
    redirect_to review_path, status: :see_other, notice: I18n.t("messages.review_sent")
  end

  private

  def load_film
    @item = items.where(kind: "movie").find(params[:id])
    @entry = current_profile.media_activities.find_by(media_item: @item)
  end

  def load_reviews
    current_review = params[:resena].to_s
    cursor = params[:cursor].to_s.first(512).presence
    if current_review.present?
      @review_id = current_review
      @page = api.comments(current_review, cursor: cursor)
    else
      @page = api.reviews(@film["id"], cursor: cursor)
    end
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
    media_item_path(@item, anchor: "resena")
  end

  def api
    @api ||= LetterboxdApi.new(current_profile)
  end
end
