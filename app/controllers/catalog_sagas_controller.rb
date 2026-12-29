class CatalogSagasController < ApplicationController
  before_action :require_administration, only: [:edit, :update, :regenerate]
  before_action :load_saga, except: :index
  before_action :load_favorite_selection, only: :show

  rescue_from CatalogSagaEdit::Invalid, with: :invalid_edit

  def index
    sagas = CatalogSaga.in_source_key(source.key).order(:title).includes(members: [:media_item, :media_collection])
    @sagas = sagas.filter_map do |saga|
      visible = saga.visible_members
      [saga, visible] if visible.any?
    end
    preload_for_presentation(@sagas.flat_map(&:second).reject { |member| member.role == "episode" }.map(&:entry))

  end

  def show
    @members = @saga.visible_members
    preload_for_presentation(@members.map(&:entry))
    @cover = @saga.cover_member(@members)
    ids = @members.filter_map(&:media_item_id)
    @progress = current_profile.media_activities.where(media_item_id: ids).index_by(&:media_item_id)
    entries = @members.select { |member| SagaEpisodeSections::ROLES.include?(member.role) }.map(&:entry)
    ActiveRecord::Associations::Preloader.new(records: entries, associations: [:file_metadata, { media_collection: :imdb_match_decisions }]).call
    @episode_sections = SagaEpisodeSections.new(members: @members, progress: @progress, requested: params[:seccion].to_s)
    @saga_navigation = SagaNavigation.new(saga: @saga, section: @episode_sections.selected&.key, origin: params[:return_url], origin_section: params[:nav_section], members: @members)
    navigate_catalog(saga_navigation: @saga_navigation)
    films = @members.select { |member| member.role == "movie" }.map do |member|
      SeriesEpisodes::Episode.new(member.entry, @progress[member.media_item_id], nil)
    end
    @saga_play = SagaEpisodeSections.play_entry(@episode_sections.selected&.cards || films)
  end

  def edit
    @members = @saga.members.includes(:media_item, :media_collection)
  end

  def update
    fields = params.permit(:title, :summary, :cover, :add_reference, :add_role, exclude: [])
    CatalogSagaEdit.new(@saga, fields).save!
    redirect_to catalog_saga_path(@saga), notice: t("sagas.saved"), status: :see_other
  end

  def regenerate
    @saga.request_generation!(force: true)
    redirect_to catalog_saga_path(@saga), notice: t("sagas.requested"), status: :see_other
  end

  private

  def preload_for_presentation(entries)
    entries.group_by(&:class).each do |model, records|
      ActiveRecord::Associations::Preloader.new(records: records, associations: model.catalog_metadata_identity_associations).call
    end
  end

  def load_saga
    @saga = CatalogSaga.in_source_key(source.key).find(params[:id])
  end

  def require_administration
    head :forbidden unless administration_allowed?
  end

  def invalid_edit
    redirect_to edit_catalog_saga_path(@saga), alert: t("sagas.invalid"), status: :see_other
  end
end
