class MediaDiscussionsController < ApplicationController
  before_action :load_title

  def rate
    value = params.expect(rating: [:value]).fetch(:value)
    if value == ""
      @title.remove_rating_by(current_profile)
    elsif !@title.rate_by(current_profile, value)
      return back_to_discussion(alert: t("messages.review_rating_invalid"))
    end
    back_to_discussion(notice: t("community.rating_saved"))
  end

  def create
    fields = params.expect(comment: [:body, :spoilers])
    comment = @title.media_comments.build(fields.merge(profile: current_profile))
    if comment.save
      back_to_discussion(notice: t("community.comment_saved"))
    else
      back_to_discussion(alert: t("community.comment_invalid", limit: MediaComment::MAX_LENGTH))
    end
  end

  def destroy
    @title.media_comments.where(profile: current_profile).find(params[:comment_id]).destroy!
    back_to_discussion(notice: t("community.comment_deleted"))
  end

  private

  def load_title
    @series = params[:tipo] == "serie"
    scope = @series ? collections.where(kind: "series") : items.where(kind: MediaItem::SCREEN_KINDS)
    @title = scope.find(params[:id])
  end

  def back_to_discussion(**messages)
    navigation = @series ? SagaNavigation.for_series(@title, params) : SagaNavigation.for_item(@title, params)
    context = navigation&.item_params || {}
    path = @series ? media_collection_path(@title, **context, anchor: "comunidad") : media_item_path(@title, **context, anchor: "comunidad")
    redirect_to path, status: :see_other, flash: { community: messages.stringify_keys }
  end
end
