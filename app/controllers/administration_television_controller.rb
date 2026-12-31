class AdministrationTelevisionController < ApplicationController
  before_action :require_administration

  def index
    @candidate = candidate_for_review
    @channel = @candidate&.existing_channel || TelevisionChannel.new(@candidate&.review_attributes || {})
    load_directory
  end

  def create
    @candidate = candidate_for_review
    @channel = TelevisionChannel.new(channel_params)
    save_channel
  end

  def update
    @candidate = candidate_for_review
    @channel = TelevisionChannel.find(params[:id])
    @channel.assign_attributes(channel_params)
    save_channel
  end

  def research
    country = params[:country]
    return head :unprocessable_entity unless TelevisionResearchModel.enabled? && TelevisionResearchModel.countries.include?(country) && !CatalogResearchAdmission.new.blocked?

    ResearchTelevisionChannelsJob.perform_later(country: country)
    redirect_to administration_tv_path, status: :see_other
  end

  def dismiss_candidate
    candidate = TelevisionChannelCandidate.pending.find(params[:id])
    candidate.update!(state: "dismissed")
    redirect_to administration_tv_path, status: :see_other
  end

  private

  def require_administration
    head :forbidden unless administration_allowed?
  end

  def channel_params
    params.expect(television_channel: [:country, :name, :official_url, :stream_url, :youtube_id, :official_embed, :authorized, :enabled])
  end

  def save_channel
    saved = TelevisionChannel.transaction do
      result = @channel.save
      if result && @candidate&.registered_by?(@channel)
        TelevisionChannelCandidate.pending.where(id: @candidate.id).update_all(state: "registered", updated_at: Time.current)
      end
      result
    end
    if saved
      redirect_to administration_tv_path, status: :see_other
    else
      load_directory
      render :index, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotUnique
    @channel.errors.add(:official_url, :taken)
    load_directory
    render :index, status: :unprocessable_entity
  end

  def candidate_for_review
    id = Integer(params[:candidate_id].to_s, 10, exception: false)
    TelevisionChannelCandidate.pending.find_by(id: id) if id&.positive?
  end

  def load_directory
    @world = TelevisionMap.new
    @country_options = @world.options
    @channels = TelevisionChannel.order(:country, :name, :id)
    @research_enabled = TelevisionResearchModel.enabled?
    @research_blocked = CatalogResearchAdmission.new.blocked?
    configured_countries = TelevisionResearchModel.countries
    @research_countries = @country_options.select { |_, code| configured_countries.include?(code) }
    @research_attempt = TelevisionResearchAttempt.order(id: :desc).first
    candidates = TelevisionChannelCandidate.pending.order(id: :desc)
    before = Integer(params[:before].to_s, 10, exception: false)
    candidates = candidates.where(id: ...before) if before&.positive?
    @research_candidates = candidates.limit(51).to_a
    if @research_candidates.size > 50
      @research_candidates.pop
      @next_candidates = @research_candidates.last.id
    end
  end
end
