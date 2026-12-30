class CatalogSagasController < ApplicationController
  before_action :require_administration, only: [:edit, :update, :regenerate]
  before_action :load_saga, except: :index
  before_action :load_favorite_selection, only: :show

  rescue_from CatalogSagaEdit::Invalid, with: :invalid_edit

  def index
    sagas = CatalogSaga.in_source_key(source.key).order(:title).includes(members: [:media_item, :media_collection])
    candidates = sagas.filter_map do |saga|
      visible = saga.visible_members
      [saga, visible] if visible.any?
    end
    preload_for_presentation(candidates.flat_map(&:second).reject { |member| member.role == "episode" }.map(&:entry))
    @sagas = candidates.filter_map do |saga, members|
      next unless saga.qualified?(members)

      visible = movie_preferences.visible_members(members)
      [saga, visible] if visible.any?
    end

  end

  def show
    @members = @saga.visible_members
    return redirect_to retired_saga_path unless @saga.qualified?(@members)

    @members = movie_preferences.visible_members(@members)
    @saga_detail = CatalogSagaDetail.new(@saga, @members)
    preload_for_presentation(@saga_detail.shown_members.map(&:entry))
    @cover = @saga.cover_member(@members)
    load_research_recommendations(@saga)
    @saga_navigation = SagaNavigation.new(saga: @saga, section: params[:seccion], origin: params[:return_url], origin_section: params[:nav_section], members: @members, hidden_ids: movie_preferences.hidden_ids)
    navigate_catalog(saga_navigation: @saga_navigation)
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
    return redirect_to edit_catalog_saga_path(@saga), alert: t("sagas.invalid") unless @saga.qualified?

    @saga.request_generation!(force: true)
    redirect_to catalog_saga_path(@saga), notice: t("sagas.requested"), status: :see_other
  end

  private

  # Old bookmarks and persisted designs keep a valid destination without
  # exposing a one-work grouping as a franchise.
  def retired_saga_path
    work = @saga.independent_works(@members).first
    return catalog_sagas_path unless work

    if work.is_a?(MediaCollection)
      section = params[:seccion]
      season = SagaEpisodeSections.series_section(section, work.id) if SagaEpisodeSections.valid_key?(section)
      media_collection_path(work, **({ temporada: season }.compact))
    else
      media_item_path(work)
    end
  end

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
