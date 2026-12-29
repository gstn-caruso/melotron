require "digest"

class AdminAccess
  def self.password_proof(profile)
    Digest::SHA256.hexdigest(profile.password_digest) if profile.password_digest?
  end

  def initialize(profile:, password_proof:, allowed_ids: ENV["MELOTRON_ADMIN_PROFILE_IDS"])
    @profile = profile
    @password_proof = password_proof
    @allowed_ids = allowed_ids.to_s.split(",").map(&:strip)
  end

  def allowed?
    return false unless @profile && @allowed_ids.include?(@profile.id.to_s)

    expected = self.class.password_proof(@profile)
    expected.present? && ActiveSupport::SecurityUtils.secure_compare(expected, @password_proof.to_s)
  end
end
