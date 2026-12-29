class PersonalCollectionsController < ApplicationController
  before_action :load_personal_collection, only: %i[show update destroy]
  before_action :load_favorite_selection, only: :show

  def index
    @personal_collections = current_profile.personal_collections.order(:name, :id)
    @new_collection = current_profile.personal_collections.build
  end

  def show
    @memberships = @personal_collection.available_entries(source)
  end

  def create
    collection = current_profile.personal_collections.build(collection_params)
    if collection.save
      redirect_to personal_collection_path(collection), notice: t("personal_collections.created"), status: :see_other
    else
      redirect_to personal_collections_path, alert: collection.errors.full_messages.to_sentence, status: :see_other
    end
  end

  def update
    if @personal_collection.update(collection_params)
      redirect_to personal_collection_path(@personal_collection), notice: t("personal_collections.renamed"), status: :see_other
    else
      redirect_to personal_collection_path(@personal_collection), alert: @personal_collection.errors.full_messages.to_sentence, status: :see_other
    end
  end

  def destroy
    @personal_collection.destroy!
    redirect_to personal_collections_path, notice: t("personal_collections.deleted"), status: :see_other
  end

  private

  def load_personal_collection
    @personal_collection = current_profile.personal_collections.find(params[:id])
  end

  def collection_params
    params.expect(personal_collection: [:name])
  end
end
