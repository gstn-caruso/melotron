class AdministrationStremioController < ApplicationController
  before_action :require_administration

  def index
    @addon = StremioAddon.new
    load_addons
  end

  def create
    @addon = StremioAddon.new(addon_params)
    save_addon
  end

  def update
    @addon = StremioAddon.find(params[:id])
    @addon.assign_attributes(addon_params)
    save_addon
  end

  private

  def require_administration
    head :forbidden unless administration_allowed?
  end

  def addon_params
    params.expect(stremio_addon: [:name, :manifest_url, :video_origin, :enabled, :authorized])
  end

  def load_addons
    @addons = StremioAddon.order(:name, :id)
  end

  def save_addon
    if @addon.save
      redirect_to administration_stremio_path, status: :see_other
    else
      load_addons
      render :index, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotUnique
    @addon.errors.add(:manifest_url, :taken)
    load_addons
    render :index, status: :unprocessable_entity
  end
end
