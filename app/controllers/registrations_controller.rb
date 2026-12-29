class RegistrationsController < ApplicationController
  skip_before_action :require_user
  rate_limit to: 15, within: 5.minutes, only: :create, with: -> {
    redirect_to sign_up_path, alert: I18n.t("messages.retry_sign_up")
  }

  def new
    @profile = Profile.new
  end

  def create
    fields = params.expect(profile: [:name, :avatar, :password])
    @profile = Profile.new(fields.except(:password))
    @profile.password = fields[:password] if fields[:password].present?
    if signup_allowed? && @profile.save
      start_profile_session(@profile, password_authenticated: @profile.password_digest?)
      redirect_to catalog_home_path
    else
      render :new, status: :unprocessable_content
    end
  rescue ActiveRecord::RecordNotUnique
    @profile.errors.add(:name, :taken)
    render :new, status: :unprocessable_content
  end

  private

  def signup_allowed?
    code = ENV["MELOTRON_SIGNUP_CODE"]
    return true if code.blank? || ActiveSupport::SecurityUtils.secure_compare(params[:signup_code].to_s, code)

    @profile.errors.add(:base, I18n.t("messages.wrong_invite"))
    false
  end
end
