class AdministrationController < ApplicationController
  before_action :require_administration

  def show
    @report = LibraryAuditReport.new(source, page: params[:pagina], size: params[:tamano])
  end

  def audit
    return redirect_to administration_path, alert: t("administration.source_unconfigured") unless source.configured?

    item = MediaItem.where(source_key: source.key).find(params[:item_id]) if params[:item_id].present?
    run = LibraryAuditRun.request!(source, item: item, verify_checksum: item.present? && params[:checksum] == "1")
    run&.enqueue
    redirect_to administration_path, status: :see_other
  end

  private

  def require_administration
    head :forbidden unless administration_allowed?
  end
end
