class MediaDiscussionsController < ApplicationController
  before_action :load_title

  def rate
    value = params.expect(rating: [:value]).fetch(:value)
    ratings = @title.media_ratings
    if value == ""
      ratings.where(profile: current_profile).delete_all
    elsif (rating = MediaRating.parse(value))
      title_key = @series ? :media_collection_id : :media_item_id
      ratings.upsert({ profile_id: current_profile.id, rating: rating }, unique_by: [title_key, :profile_id])
    else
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
    path = @series ? media_collection_path(@title, anchor: "comunidad") : media_item_path(@title, anchor: "comunidad")
    redirect_to path, status: :see_other, flash: { community: messages.stringify_keys }
  end
end
