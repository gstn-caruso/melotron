class ManualMetadataController < ApplicationController
  before_action :require_administration
  before_action :load_entry

  def edit
    @editor = ManualMetadataEdit.new(@entry)
  end

  def update
    @editor = ManualMetadataEdit.new(@entry, params: params.expect(metadata: [
      :baseline, :title, :year, :synopsis, :genres, :countries, :director, :cast,
      :artist, :performer, :composer, :conductor, :arranger, :producer, :artwork, { reset: [] }
    ]))
    if @editor.save
      redirect_to (@entry.is_a?(MediaCollection) ? media_collection_path(@entry) : media_item_path(@entry)), notice: t("manual_metadata.saved"), status: :see_other
    else
      render :edit, status: :unprocessable_content
    end
  end

  private

  def require_administration
    head :forbidden unless administration_allowed?
  end

  def load_entry
    @entry = (request.path_parameters[:entry_type] == "collection" ? collections : items).find(params[:id])
    return head :not_found unless @entry.editable_metadata?

    navigate_catalog(folder: @entry.category, tab: { "movie" => "movies", "series" => "series", "album" => "music" }.fetch(@entry.kind))
  end
end
