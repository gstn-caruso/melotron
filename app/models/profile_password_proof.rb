require "digest"

class ProfilePasswordProof
  def self.for(profile)
    Digest::SHA256.hexdigest(profile.password_digest) if profile&.password_digest?
  end

  def self.valid?(profile, proof)
    expected = self.for(profile)
    expected.present? && ActiveSupport::SecurityUtils.secure_compare(expected, proof.to_s)
  end
end
