class MediaDiscussionsController < ApplicationController
  before_action :load_title

  def create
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

  def destroy
    @title.media_comments.where(profile: current_profile).find(params[:comment_id]).destroy!
    back_to_discussion(notice: t("community.comment_deleted"))
  end

  private

  def load_title
    @series = params[:tipo] == "serie"
    scope = @series ? collections.where(kind: "series") : items
    @title = scope.find(params[:id])
    raise ActiveRecord::RecordNotFound unless @series || @title.screen_feedback_supported?
  end

  def back_to_discussion(**messages)
    navigation = @series ? SagaNavigation.for_series(@title, params, hidden_ids: movie_preferences.hidden_ids) : SagaNavigation.for_item(@title, params, hidden_ids: movie_preferences.hidden_ids)
    context = navigation&.item_params || {}
    path = @series ? media_collection_path(@title, **context, anchor: "comunidad") : media_item_path(@title, **context, anchor: "comunidad")
    redirect_to path, status: :see_other, flash: { community: messages.stringify_keys }
  end
end
