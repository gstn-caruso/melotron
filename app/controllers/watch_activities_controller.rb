class WatchActivitiesController < ApplicationController
  before_action :load_favorite_selection

  def update
    item = items.find(params[:id])
    return head :not_found unless item.video_preferences_supported?
    operation = params[:operation].presence_in(%w[dismiss watched unwatched])
    return head :unprocessable_content unless operation

    activity = if operation == "dismiss"
      current_profile.media_activities.find_by(media_item: item)
    else
      current_profile.media_activities.create_or_find_by!(media_item: item)
    end
    activity&.change_watch_state!(operation)

    if params[:from] == "home" && operation == "dismiss"
      return redirect_to catalog_home_path, status: :see_other if HomeTheme.enabled?

      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: turbo_stream.replace("continue-watching", partial: "catalog/continue_watching",
            locals: { entries: ContinueWatching.new(profile: current_profile, items: items).entries })
        end
        format.html { redirect_to catalog_home_path, status: :see_other }
      end
    else
      navigation = SagaNavigation.for_item(item, params, hidden_ids: movie_preferences.hidden_ids)
      context = SeriesPlaybackContext.for(item, params, hidden_ids: movie_preferences.hidden_ids) unless navigation
      redirect_to media_item_path(item, **(navigation&.item_params || context&.playback_params || {}), anchor: "watch-status"), status: :see_other
    end
  end
end
