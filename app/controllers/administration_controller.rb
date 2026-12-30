class AdministrationController < ApplicationController
  before_action :require_administration, except: :performance

  def show
    @report = LibraryAuditReport.new(source, page: params[:pagina], size: params[:tamano])
  end

  def performance
    return head :not_found unless MelotronPerformance.enabled?
    return head :forbidden unless performance_allowed?

    @performance = PerformanceReport.new
  end

  def metrics
    return head :not_found unless MelotronPerformance.enabled?

    render plain: PerformanceReport.metrics, content_type: "text/plain; version=0.0.4; charset=utf-8"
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
