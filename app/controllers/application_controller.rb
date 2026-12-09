class ApplicationController < ActionController::Base
  around_action :use_locale
  before_action :prevent_shared_cache
  before_action :require_user
  helper_method :current_profile

  rescue_from MediaSource::Unavailable do |error|
    render plain: error.message, status: :not_found
  end

  private

  def use_locale(&action)
    preferences = request.headers["Accept-Language"].to_s.split(",").filter_map do |entry|
      language, weight = entry.strip.split(";q=", 2)
      base = language.to_s.downcase.split(/[-_]/).first
      priority = weight ? Float(weight, exception: false) : 1.0
      [base, priority] if %w[es en].include?(base) && priority&.positive?
    end
    locale = preferences.max_by(&:last)&.first || I18n.default_locale
    I18n.with_locale(locale, &action)
  end

  def current_profile
    @current_profile ||= Profile.find_by(id: session[:profile_id]) if session[:profile_id]
  end

  def require_user
    return if current_profile

    redirect_to sign_in_path
  end

  def start_profile_session(profile)
    reset_session
    session[:profile_id] = profile.id
  end

  def source
    @source ||= MediaSource.new
  end

  def items
    MediaItem.in_source(source)
  end

  def collections
    MediaCollection.in_source(source)
  end

  def prevent_shared_cache
    response.headers["Cache-Control"] = "no-store"
  end
end
