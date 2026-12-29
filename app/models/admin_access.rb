class AdminAccess
  def self.password_proof(profile)
    ProfilePasswordProof.for(profile)
  end

  def self.configured?(profile, allowed_ids: ENV["MELOTRON_ADMIN_PROFILE_IDS"])
    profile.present? && allowed_ids.to_s.split(",").map(&:strip).include?(profile.id.to_s)
  end

  def initialize(profile:, password_proof:, allowed_ids: ENV["MELOTRON_ADMIN_PROFILE_IDS"])
    @profile = profile
    @password_proof = password_proof
    @allowed_ids = allowed_ids
  end

  def allowed?
    return false unless self.class.configured?(@profile, allowed_ids: @allowed_ids)

    ProfilePasswordProof.valid?(@profile, @password_proof)
  end
end
