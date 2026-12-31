class TelevisionController < ApplicationController
  def show
    @world = TelevisionMap.new
    @country = @world.country(params.fetch(:pais, "AR"))
    return head :not_found unless @country

    @directory = TelevisionChannels.new(map: @world)
    @channels = @directory.for(@country)
    # Native playback is restricted to configured HTTPS origins; each
    # embedded origin is explicitly supported and tied to the selected country. This
    # page uses full navigations so the response policy is actually applied.
    origins = @channels.filter_map(&:frame_source).uniq
    frames = origins.any? ? origins.join(" ") : "'none'"
    media = (["'self'"] + @channels.filter_map(&:stream_origin).uniq).join(" ")
    response.set_header("Content-Security-Policy", "frame-src #{frames}; media-src #{media}; object-src 'none'; base-uri 'self'")
    navigate_catalog(tab: "live-tv")
  end
end
