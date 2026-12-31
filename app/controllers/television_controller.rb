class TelevisionController < ApplicationController
  def show
    @world = TelevisionMap.new
    @country = @world.country(params.fetch(:pais, "AR"))
    return head :not_found unless @country

    @directory = TelevisionChannels.new(map: @world)
    @channels = @directory.for(@country)
    navigate_catalog(tab: "live-tv")
  end
end
