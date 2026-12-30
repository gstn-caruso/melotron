require "digest"

class ProfilesController < ApplicationController
  INTEGRATIONS = { "lastfm" => "Last.fm", "letterboxd" => "Letterboxd" }.freeze

  rescue_from ProfileSources::Error do |error|
    redirect_to profiles_path, alert: error.message
  end
  rescue_from LetterboxdApi::Error do |error|
    redirect_to profiles_path, alert: error.message
  end

  def index
  end

  def hidden_movies
    @hidden_movies = MediaItem.where(source_key: source.key, kind: MediaItem::VIDEO_KINDS, id: movie_preferences.hidden_ids.to_a).order_display_title
  end

  def statistics
    unless current_profile.password_digest?
      return redirect_to profiles_path, alert: t("statistics.protect_profile")
    end

    unless profile_password_verified?
      return redirect_to sign_in_path(perfil: current_profile.id), alert: t("statistics.verify_profile")
    end

    @statistics = ProfileStatistics.new(current_profile)
  end

  def integration
    @provider = params[:provider]
    @integration_name = INTEGRATIONS.fetch(@provider) { raise ActiveRecord::RecordNotFound }
    if @provider == "lastfm"
      @artists = current_profile.lastfm_artists
      return
    end

    @integration_items = current_profile.integration_items.where(provider: @provider).order(occurred_at: :desc, id: :desc).to_a
  end

  def avatar
    if current_profile.update(avatar: params[:avatar])
      redirect_to profiles_path, notice: I18n.t("messages.avatar_saved")
    else
      redirect_to profiles_path, alert: I18n.t("messages.wrong_avatar")
    end
  end

  def accent
    color = params[:reset] == "1" ? nil : params[:accent_color].to_s
    if current_profile.update(accent_color: color)
      redirect_to profiles_path, status: :see_other, notice: t("messages.accent_saved")
    else
      redirect_to profiles_path, status: :see_other, alert: t("messages.wrong_accent")
    end
  end

  def password
    # A misconfigured passwordless administrator can be selected by anyone.
    # Only the operator may set the initial password of an allowlisted ID.
    return head :forbidden if AdminAccess.configured?(current_profile) && !current_profile.password_digest?

    saved = current_profile.with_lock do
      params[:password].present? && !current_profile.password_digest? &&
        current_profile.update(password: params[:password])
    end
    if saved
      start_profile_session(current_profile, password_authenticated: true)
      return redirect_to(profiles_path, notice: I18n.t("messages.password_saved"))
    end

    redirect_to profiles_path, alert: I18n.t("messages.password_length")
  end

  def lastfm
    ProfileSources.new(current_profile).sync_lastfm(params[:username].presence || current_profile.lastfm_name)
    redirect_to profiles_path, notice: I18n.t("messages.lastfm_synced")
  end

  def lastfm_credentials
    credentials = params.expect(lastfm: [:api_key, :api_secret])
    key = credentials[:api_key].to_s.strip
    secret = credentials[:api_secret].to_s.strip
    if key.blank? && secret.blank?
      return redirect_to(profiles_path, status: :see_other, alert: I18n.t("messages.lastfm_empty"))
    end

    if current_profile.update_lastfm_credentials(api_key: key, api_secret: secret)
      session.delete(:lastfm_state)
      redirect_to profiles_path, status: :see_other, notice: I18n.t("messages.lastfm_saved")
    else
      redirect_to profiles_path, status: :see_other, alert: I18n.t("messages.lastfm_invalid")
    end
  end

  def letterboxd
    ProfileSources.new(current_profile).sync_letterboxd(params[:username].presence || current_profile.letterboxd_name)
    redirect_to profiles_path, notice: I18n.t("messages.letterboxd_synced")
  end

  def letterboxd_csv
    count = ProfileSources.new(current_profile).import_letterboxd(params[:csv])
    redirect_to profiles_path, notice: t("messages.letterboxd_imported", count: count)
  end

  def authorize_letterboxd
    return redirect_to(profiles_path, alert: I18n.t("messages.letterboxd_require_password")) unless current_profile.password_digest?

    state = SecureRandom.urlsafe_base64(32)
    callback = letterboxd_callback_profiles_url
    session[:letterboxd_state] = [state, current_profile.id, Time.current.to_i, callback]
    redirect_to LetterboxdApi.new(current_profile).authorization_url(callback, state), allow_other_host: true
  end

  def letterboxd_callback
    state, profile_id, issued_at, callback = session.delete(:letterboxd_state)
    valid = issued_at && issued_at > 15.minutes.ago.to_i && profile_id == current_profile.id &&
      ActiveSupport::SecurityUtils.secure_compare(state, params[:state].to_s)
    unless valid && params[:code].present? && current_profile.password_digest?
      return redirect_to(profiles_path, alert: I18n.t("messages.letterboxd_auth_cancelled"))
    end

    LetterboxdApi.new(current_profile).connect(params[:code], callback)
    redirect_to profiles_path, notice: I18n.t("messages.letterboxd_connected")
  end

  def imdb_csv
    entries = ImdbItems.import(params[:csv])
    return redirect_to(profiles_path, alert: I18n.t("messages.imdb_empty")) if entries.empty?

    current_profile.with_lock do
      merged = current_profile.imdb_import.deep_merge(entries)
      current_profile.update!(imdb_import: merged)
    end
    redirect_to profiles_path, notice: t("messages.imdb_imported", count: entries.size)
  end

  def disconnect
    case params[:service]
    when "lastfm"
      current_profile.update!(lastfm_api_key: nil, lastfm_api_secret: nil,
        lastfm_name: nil, lastfm_artists: [], lastfm_synced_at: nil)
      session.delete(:lastfm_state)
    when "letterboxd"
      current_profile.with_lock do
        current_profile.update!(letterboxd_name: nil, letterboxd_feed: [], letterboxd_import: {}, letterboxd_synced_at: nil, letterboxd_oauth: {})
        current_profile.integration_items.where(provider: "letterboxd").delete_all
      end
      session.delete(:letterboxd_state)
    when "imdb"
      current_profile.update!(imdb_import: {})
    end
    redirect_to profiles_path, notice: I18n.t("messages.account_disconnected")
  end

  def authorize_lastfm
    return redirect_to(profiles_path, alert: I18n.t("messages.lastfm_require_secret")) unless current_profile.lastfm_auth?

    state = SecureRandom.urlsafe_base64(24)
    session[:lastfm_state] = [state, current_profile.id, Time.current.to_i, lastfm_credentials_digest]
    callback = lastfm_callback_profiles_url(state: state)
    query = URI.encode_www_form(api_key: current_profile.lastfm_api_key, cb: callback)
    redirect_to "https://www.last.fm/api/auth/?#{query}", allow_other_host: true
  end

  def lastfm_callback
    state, profile_id, issued_at, credentials_digest = session.delete(:lastfm_state)
    valid = issued_at && issued_at > 15.minutes.ago.to_i && profile_id == current_profile.id &&
      credentials_digest == lastfm_credentials_digest &&
      ActiveSupport::SecurityUtils.secure_compare(state.to_s, params[:state].to_s)
    return redirect_to(profiles_path, alert: I18n.t("messages.lastfm_expired")) unless valid && params[:token].present?

    ProfileSources.new(current_profile).authenticate_lastfm(params[:token])
    redirect_to profiles_path, notice: I18n.t("messages.lastfm_connected")
  end

  private

  def lastfm_credentials_digest
    credentials = [current_profile.lastfm_api_key, current_profile.lastfm_api_secret]
    Digest::SHA256.hexdigest(credentials.to_json)
  end
end
