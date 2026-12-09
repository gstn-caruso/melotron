class PwaController < ApplicationController
  skip_before_action :require_user
  skip_forgery_protection only: :service_worker

  def manifest
    render formats: [:json], content_type: "application/manifest+json", layout: false
  end

  def service_worker
    render "pwa/service-worker", formats: [:js], layout: false
  end

  def offline
    I18n.with_locale(params[:idioma] == "en" ? :en : :es) do
      render layout: false
    end
  end
end
