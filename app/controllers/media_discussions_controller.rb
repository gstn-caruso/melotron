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
    return publish_feedback if params.key?(:feedback)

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

  def publish_feedback
    feedback = params.expect(feedback: [:body, :rating, :spoilers])
    result = MediaFeedback.new(@title, profile: current_profile).publish(**feedback.to_h.symbolize_keys)
    case result
    when :saved
      back_to_discussion(notice: t("community.feedback_saved"))
    when :invalid_rating
      back_to_discussion(alert: t("community.rating_invalid"))
    when :invalid_comment
      back_to_discussion(alert: t("community.comment_invalid", limit: MediaComment::MAX_LENGTH))
    when :empty
      back_to_discussion(alert: t("community.feedback_empty"))
    end
  end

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
