class PersonalCollectionEntriesController < ApplicationController
  before_action :load_personal_collection

  def create
    title = case params[:entry_type]
    when "item" then items.find(params[:entry_id])
    when "collection" then collections.find(params[:entry_id])
    else return head :bad_request
    end

    @personal_collection.add(title, source: source)
    redirect_to title.is_a?(MediaItem) ? media_item_path(title) : media_collection_path(title),
      notice: t("personal_collections.added", name: @personal_collection.name), status: :see_other
  end

  def update
    return head :bad_request unless %w[up down].include?(params[:direction])

    membership = @personal_collection.move(Integer(params[:id], exception: false), params[:direction], source: source)
    anchor = ActionView::RecordIdentifier.dom_id(membership.title_entry, "personal_collection")
    redirect_to personal_collection_path(@personal_collection, anchor: anchor), status: :see_other
  end

  def destroy
    @personal_collection.remove(params[:id])
    redirect_to personal_collection_path(@personal_collection), notice: t("personal_collections.removed"), status: :see_other
  end

  private

  def load_personal_collection
    @personal_collection = current_profile.personal_collections.find(params[:personal_collection_id])
  end
end
