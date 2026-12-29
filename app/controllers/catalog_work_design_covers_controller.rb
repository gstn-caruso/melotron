class CatalogWorkDesignCoversController < ApplicationController
  def show
    design = CatalogWorkDesign.find_by!(id: params[:id], source_key: source.key)
    entry = CatalogWorkDesignInput.resolve(source.key, design.reference)
    path = design.cover_path_for(entry) if entry
    return head :not_found unless path

    send_file path, type: "image/png", disposition: "inline"
  end
end
