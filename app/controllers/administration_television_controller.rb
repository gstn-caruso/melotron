class AdministrationTelevisionController < ApplicationController
  before_action :require_administration

  def index
    @channel = TelevisionChannel.new
    load_directory
  end

  def create
    @channel = TelevisionChannel.new(channel_params)
    save_channel
  end

  def update
    @channel = TelevisionChannel.find(params[:id])
    @channel.assign_attributes(channel_params)
    save_channel
  end

  private

  def require_administration
    head :forbidden unless administration_allowed?
  end

  def channel_params
    params.expect(television_channel: [:country, :name, :official_url, :stream_url, :youtube_id, :official_embed, :authorized, :enabled])
  end

  def save_channel
    if @channel.save
      redirect_to administration_tv_path, status: :see_other
    else
      load_directory
      render :index, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotUnique
    @channel.errors.add(:official_url, :taken)
    load_directory
    render :index, status: :unprocessable_entity
  end

  def load_directory
    @world = TelevisionMap.new
    @country_options = @world.options
    @channels = TelevisionChannel.order(:country, :name, :id)
  end
end
