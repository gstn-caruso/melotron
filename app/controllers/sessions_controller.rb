class SessionsController < ApplicationController
  skip_before_action :require_user, only: [:new, :create]
  rate_limit to: 10, within: 3.minutes, only: :create, with: -> {
    redirect_to sign_in_path, alert: I18n.t("messages.retry_sign_in")
  }

  def new
    @profiles = Profile.order(:name)
    @selected = @profiles.find_by(id: params[:perfil]) if params[:perfil].present?
  end

  def create
    profile = if params[:profile_id].present?
      Profile.find_by(id: params[:profile_id])
    else
      Profile.where("name = ? COLLATE NOCASE", params[:name].to_s.strip).first
    end
    if profile && (!profile.password_digest? || profile.authenticate(params[:password].to_s))
      start_profile_session(profile, password_authenticated: profile.password_digest?)
      redirect_to catalog_home_path
    else
      redirect_to sign_in_path(perfil: profile&.id), alert: I18n.t("messages.wrong_password")
    end
  end

  def destroy
    reset_session
    redirect_to sign_in_path, status: :see_other, notice: I18n.t("messages.signed_out")
  end
end
